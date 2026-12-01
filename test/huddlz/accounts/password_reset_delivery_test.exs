defmodule Huddlz.Accounts.PasswordResetDeliveryTest do
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  alias Huddlz.Accounts
  alias Huddlz.Accounts.PasswordResetDelivery
  alias Huddlz.Accounts.User

  defmodule ProbeSender do
    @moduledoc false
    use AshAuthentication.Sender

    @impl true
    def send(user, token, opts) do
      Kernel.send(opts[:probe], {:reset_link, user, token, opts})
      if opts[:interrupt?], do: Process.exit(self(), :kill)
      :ok
    end
  end

  setup do
    user = generate(user_with_password(password: "Password123!"))
    %{user: user, address: to_string(user.email)}
  end

  describe "requesting a reset" do
    test "mails nothing itself: the link is mailed by the job", %{address: address} do
      request_reset(address)
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_received {:email,
                       %Swoosh.Email{subject: "Reset your password", to: [{"", ^address}]} = email}

      assert {:ok, _} = reset_password(link_token(email))
    end

    test "records who asked and the address, and never the link", %{user: user, address: address} do
      request_reset(address)

      assert [%Oban.Job{args: args} = job] = all_enqueued(worker: PasswordResetDelivery)
      assert %{"user_id" => id, "email" => ^address, "ticket" => ticket} = args
      assert id == user.id
      assert map_size(args) == 3
      # The request's own record: stored with the account's tokens, so
      # whatever ends those ends the request.
      assert ["password_reset_request", "user?id=" <> ^id] = stored(ticket)

      assert :ok = PasswordResetDelivery.deliver(job, probed(self()))
      assert_received {:reset_link, _user, token, _opts}

      %{rows: rows} = Repo.query!("SELECT args::text, meta::text, errors::text FROM oban_jobs")
      refute Enum.any?(List.flatten(rows), &(&1 =~ token))
    end

    test "records nothing for an address without an account" do
      request_reset("nobody-#{System.unique_integer([:positive])}@example.com")

      refute_enqueued(worker: PasswordResetDelivery)
    end
  end

  describe "the job" do
    test "rescue after an interrupted handoff mails a replacement and revokes the previous link",
         %{
           address: address
         } do
      request_reset(address)
      [job] = all_enqueued(worker: PasswordResetDelivery)
      strategy = probed(self(), interrupt?: true)
      supervisor = start_supervised!(Task.Supervisor)

      task =
        Task.Supervisor.async_nolink(supervisor, fn ->
          PasswordResetDelivery.deliver(job, strategy)
        end)

      assert {:exit, :killed} = Task.yield(task)
      assert_received {:reset_link, _user, original, _opts}

      rescued = %{Repo.reload!(job) | attempt: 2}

      assert :ok = PasswordResetDelivery.deliver(rescued, probed(self()))
      assert_received {:reset_link, _, replacement, _}
      assert {:error, _} = reset_password(original)
      assert {:ok, _} = reset_password(replacement)
      assert :ok = PasswordResetDelivery.deliver(Repo.reload!(job), probed(self()))
      refute_received {:reset_link, _, _, _}
    end

    test "rescue after the send was recorded keeps the link even if the ticket is still open", %{
      address: address
    } do
      request_reset(address)
      [job] = all_enqueued(worker: PasswordResetDelivery)

      rescued =
        Repo.update!(Ecto.Changeset.change(job, attempt: 2, meta: %{"mail_handoff" => "sent"}))

      assert ["password_reset_request", _] = stored(job.args["ticket"])
      assert :ok = PasswordResetDelivery.deliver(rescued, probed(self()))
      refute_received {:reset_link, _, _, _}
    end

    test "rescue before minting mails through the configured sender", %{
      user: user,
      address: address
    } do
      request_reset(address)
      [job] = all_enqueued(worker: PasswordResetDelivery)

      job = %{job | attempt: 2, args: Map.put(job.args, "tenant", "a-tenant")}

      assert :ok = PasswordResetDelivery.deliver(job, probed(self(), from: :settings))

      assert_received {:reset_link, %User{id: id}, token, opts}
      assert id == user.id

      assert {:ok, %{"act" => "reset_password_with_token"} = claims, User} =
               AshAuthentication.Jwt.verify(token, User)

      # Only the reset action and standard JWT claims travel in the URL.
      assert Map.keys(claims) -- ~w(act aud exp iat iss jti nbf sub) == []

      assert opts[:probe] == self()
      assert opts[:from] == :settings
      assert opts[:tenant] == "a-tenant"
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    end

    test "mails nothing once the account has left the address", %{user: user, address: address} do
      request_reset(address)
      Ash.Seed.update!(user, %{email: "moved-#{user.id}@example.com"})

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
      assert stored_links(user) == 0
    end

    test "mails nothing for an account that is gone" do
      assert :ok =
               perform_job(PasswordResetDelivery, %{
                 user_id: Ash.UUID.generate(),
                 email: "gone@example.com"
               })

      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    end
  end

  describe "a request still waiting in the queue is void once" do
    setup %{address: address} do
      request_reset(address)
      [%Oban.Job{args: %{"ticket" => ticket}}] = all_enqueued(worker: PasswordResetDelivery)
      %{ticket: ticket}
    end

    test "the account is suspended", %{user: user, ticket: ticket} do
      admin = generate(user(role: :admin))
      {:ok, _} = Accounts.suspend_user(user, "Spam", actor: admin)

      assert_void(user, ticket)
    end

    test "the password is changed", %{user: user, ticket: ticket} do
      change_password!(user)

      assert_void(user, ticket)
    end

    test "the password is reset with a link from an earlier request", %{
      user: user,
      address: address
    } do
      assert %{success: 1} = Oban.drain_queue(queue: :notifications)
      assert_received {:email, %Swoosh.Email{subject: "Reset your password"} = earlier}

      request_reset(address)
      [%Oban.Job{args: %{"ticket" => waiting}}] = all_enqueued(worker: PasswordResetDelivery)
      assert {:ok, _} = reset_password(link_token(earlier))

      assert ["revocation", _subject] = stored(waiting)
      assert %{failure: 0} = Oban.drain_queue(queue: :notifications)
      assert ["completed", "completed"] = delivery_outcomes(user)
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
      assert stored_links(user) == 0
    end

    test "the account is deleted", %{user: user, ticket: ticket} do
      {:ok, _} = Accounts.delete_account(user, "Password123!", actor: user)

      assert_void(user, ticket)
    end
  end

  test "a request made while the account is suspended is mailed, as before", %{
    user: user,
    address: address
  } do
    admin = generate(user(role: :admin))
    {:ok, _} = Accounts.suspend_user(user, "Spam", actor: admin)
    Oban.drain_queue(queue: :notifications)

    request_reset(address)
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)

    assert ["completed"] = delivery_outcomes(user)
    assert_received {:email, %Swoosh.Email{subject: "Reset your password", to: [{"", ^address}]}}
  end

  test "a request left waiting longer than a link lasts is mailed nothing", %{
    user: user,
    address: address
  } do
    request_reset(address)
    [%Oban.Job{args: %{"ticket" => ticket}}] = all_enqueued(worker: PasswordResetDelivery)

    %{num_rows: 1} =
      Repo.query!("UPDATE tokens SET expires_at = now() - interval '1 second' WHERE jti = $1", [
        ticket
      ])

    assert %{success: 1, failure: 0} = Oban.drain_queue(queue: :notifications)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    assert stored_links(user) == 0
  end

  test "a request is spent once its link is mailed", %{user: user, address: address} do
    request_reset(address)
    [job] = all_enqueued(worker: PasswordResetDelivery)

    assert :ok = perform_job(PasswordResetDelivery, job.args)
    assert_received {:email, %Swoosh.Email{subject: "Reset your password"}}

    # Run again, as a queue does when it loses track of a finished job.
    assert :ok = perform_job(PasswordResetDelivery, job.args)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    assert stored_links(user) == 1
  end

  # The request's ticket was revoked with the account's tokens, and the job
  # then ran to completion without storing or mailing a link.
  defp assert_void(user, ticket) do
    assert ["revocation", _subject] = stored(ticket)
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)
    assert ["completed"] = delivery_outcomes(user)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    assert stored_links(user) == 0
  end

  defp delivery_outcomes(user) do
    Repo.query!(
      "SELECT state FROM oban_jobs WHERE worker = $1 AND args->>'user_id' = $2 ORDER BY id",
      [inspect(PasswordResetDelivery), user.id]
    ).rows
    |> List.flatten()
  end

  defp stored(jti) do
    %{rows: [row]} = Repo.query!("SELECT purpose, subject FROM tokens WHERE jti = $1", [jti])
    row
  end

  defp change_password!(user) do
    user
    |> Ash.Changeset.for_update(
      :change_password,
      %{
        current_password: "Password123!",
        password: "Another456!",
        password_confirmation: "Another456!"
      },
      actor: user
    )
    |> Ash.update!()
  end

  defp probed(probe, extra \\ []) do
    strategy = AshAuthentication.Info.strategy!(User, :password)
    sender = {ProbeSender, [probe: probe] ++ extra}
    %{strategy | resettable: %{strategy.resettable | sender: sender}}
  end

  defp request_reset(email) do
    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: email})
    |> Ash.run_action!()
  end

  defp reset_password(token) do
    {:ok, strategy} = AshAuthentication.Info.strategy(User, :password)

    AshAuthentication.Strategy.action(strategy, :reset, %{
      "reset_token" => token,
      "password" => "Replaced123!",
      "password_confirmation" => "Replaced123!"
    })
  end

  defp stored_links(user) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM tokens WHERE subject = $1 AND purpose = 'password_reset'",
        ["user?id=" <> user.id]
      )

    count
  end

  defp link_token(email) do
    [_, token] = Regex.run(~r{/reset/([^\s"'<>]+)}, email.html_body)
    token
  end
end
