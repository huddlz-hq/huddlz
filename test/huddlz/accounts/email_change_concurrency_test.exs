defmodule Huddlz.Accounts.EmailChangeConcurrencyTest do
  use ExUnit.Case, async: false
  import Huddlz.Generator
  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Accounts
  alias Huddlz.Accounts.EmailChange
  alias Huddlz.Accounts.User
  alias Huddlz.Repo

  defmodule RecordProbe do
    @moduledoc """
    A mailer that looks a reset link up on a connection of its own as the
    mail is handed over, so it sees only what has been committed.
    """
    use Swoosh.Adapter

    @impl true
    def deliver(email, config) do
      [_, link] = Regex.run(~r{/reset/([^\s"'<>]+)}, email.html_body)
      {:ok, %{"jti" => jti}} = AshAuthentication.Jwt.peek(link)

      rows =
        fn -> Sandbox.unboxed_run(Repo, fn -> on_record(jti) end) end
        |> Task.async()
        |> Task.await()

      send(config[:probe], {:on_record_when_mailed, email, rows})
      {:ok, %{}}
    end

    defp on_record(jti) do
      Repo.query!("SELECT purpose, subject, pg_backend_pid() FROM tokens WHERE jti = $1", [jti]).rows
    end
  end

  test "simultaneous inbox approvals complete the change exactly once" do
    Sandbox.unboxed_run(Repo, fn ->
      user = generate(user_with_password(password: "Password123!"))
      replacement = "concurrent-#{user.id}@example.com"
      cleanup([user], [replacement])
      {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
      Oban.drain_queue(queue: :notifications)
      tokens = [token(to_string(user.email)), token(replacement)]

      results = race(Enum.map(tokens, fn token -> fn -> EmailChange.approve(token) end end))
      assert Enum.count(results, &match?({:ok, _}, &1)) == 2
      assert Enum.count(results, &match?({:ok, %{pending_email_change: nil}}, &1)) == 1
      assert to_string(Accounts.get_user!(user.id).email) == replacement
      for token <- tokens, do: assert({:error, _} = EmailChange.approve(token))
    end)
  end

  test "competing completions cannot assign the same address to two accounts" do
    Sandbox.unboxed_run(Repo, fn ->
      users = Enum.map(1..2, fn _ -> generate(user_with_password(password: "Password123!")) end)
      replacement = "contested-#{Ash.UUID.generate()}@example.com"
      cleanup(users, [replacement])

      for user <- users do
        {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
      end

      Oban.drain_queue(queue: :notifications)
      for user <- users, do: assert({:ok, _} = EmailChange.approve(token(to_string(user.email))))
      tokens = [token(replacement), token(replacement)]
      results = race(Enum.map(tokens, fn token -> fn -> EmailChange.approve(token) end end))
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, _}, &1)) == 1
      reloaded = Enum.map(users, &Accounts.get_user!(&1.id))
      assert Enum.count(reloaded, &(to_string(&1.email) == replacement)) == 1

      for user <- reloaded, to_string(user.email) != replacement do
        original = Enum.find(users, &(&1.id == user.id))
        assert user.email == original.email
      end
    end)
  end

  test "simultaneous resends consume one account allowance" do
    Sandbox.unboxed_run(Repo, fn ->
      user = generate(user_with_password(password: "Password123!"))
      replacement = "resend-race-#{user.id}@example.com"
      cleanup([user], [replacement])
      {:ok, pending} = Accounts.change_email(user, replacement, "Password123!", actor: user)

      resend = fn ->
        pending
        |> Ash.Changeset.for_update(
          :resend_email_change,
          %{request_id: pending.pending_email_change["id"]},
          actor: pending
        )
        |> Ash.update()
      end

      results = race([resend, resend])
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, _}, &1)) == 1
    end)
  end

  test "a reset asked for at the original address mails no link once the final approval lands first" do
    Sandbox.unboxed_run(Repo, fn ->
      {user, original, replacement, final_approval} = change_awaiting_final_approval("in-flight")
      request_reset(original)
      parent = self()

      approval =
        held_open(parent, :approved, fn -> EmailChange.approve(final_approval) end)

      assert_receive :approved, 5_000
      delivery = Task.async(fn -> Sandbox.unboxed_run(Repo, &deliver_reset_mail/0) end)
      # A delivery that does not wait for the approval would be done by now.
      refute Task.yield(delivery, 500)
      send(approval.pid, :commit)
      assert {:ok, {:ok, _}} = Task.await(approval, 10_000)
      assert %{success: 1, failure: 0} = Task.await(delivery, 10_000)

      assert to_string(Accounts.get_user!(user.id).email) == replacement
      assert ["completed"] = delivery_outcomes(user)
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    end)
  end

  test "a reset mailed as the final approval lands never leaves a working link at the original address" do
    # Whichever takes the account's lock first, the other waits for it: either
    # no link is mailed, or the mailed link is revoked by the approval.
    for round <- 1..6 do
      Sandbox.unboxed_run(Repo, fn ->
        {user, original, replacement, final_approval} =
          change_awaiting_final_approval("racing-#{round}")

        request_reset(original)

        [delivered, approved] =
          race([&deliver_reset_mail/0, fn -> EmailChange.approve(final_approval) end])

        assert %{success: 1, failure: 0} = delivered
        assert ["completed"] = delivery_outcomes(user)
        assert {:ok, _} = approved
        assert to_string(Accounts.get_user!(user.id).email) == replacement

        receive do
          {:email, %Swoosh.Email{subject: "Reset your password", to: [{"", ^original}]} = email} ->
            assert {:error, _} = reset_password(link_token(email, "Reset password"))
        after
          0 -> :ok
        end
      end)
    end
  end

  test "a reset link mailed before the final approval is revoked by it" do
    Sandbox.unboxed_run(Repo, fn ->
      {_user, original, _replacement, final_approval} = change_awaiting_final_approval("mailed")
      request_reset(original)
      assert %{success: 1, failure: 0} = deliver_reset_mail()

      assert_received {:email,
                       %Swoosh.Email{subject: "Reset your password", to: [{"", ^original}]} =
                         email}

      assert {:ok, _} = EmailChange.approve(final_approval)
      assert {:error, _} = reset_password(link_token(email, "Reset password"))
    end)
  end

  test "a reset asked for while the final approval is uncommitted waits, and records nothing" do
    Sandbox.unboxed_run(Repo, fn ->
      {user, original, replacement, final_approval} = change_awaiting_final_approval("asked")
      parent = self()

      approval =
        held_open(parent, :approved, fn -> EmailChange.approve(final_approval) end)

      assert_receive :approved, 5_000
      request = Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> request_reset(original) end) end)
      # A request that does not wait for the approval would be done by now.
      refute Task.yield(request, 500)
      send(approval.pid, :commit)
      assert {:ok, {:ok, _}} = Task.await(approval, 10_000)
      assert :ok = Task.await(request, 10_000)

      assert to_string(Accounts.get_user!(user.id).email) == replacement
      assert [] = delivery_outcomes(user)
      assert %{failure: 0} = deliver_reset_mail()
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    end)
  end

  test "a reset asked for before a suspension mails no link once the suspension lands first" do
    Sandbox.unboxed_run(Repo, fn ->
      user = generate(user_with_password(password: "Password123!"))
      admin = generate(user(role: :admin))
      cleanup([user, admin], [])
      request_reset(to_string(user.email))
      parent = self()

      suspension =
        held_open(parent, :suspended, fn ->
          Accounts.suspend_user(user, "Spam", actor: admin)
        end)

      assert_receive :suspended, 5_000
      delivery = Task.async(fn -> Sandbox.unboxed_run(Repo, &deliver_reset_mail/0) end)
      # A delivery that does not wait for the suspension would be done by now.
      refute Task.yield(delivery, 500)
      send(suspension.pid, :commit)
      assert {:ok, {:ok, _}} = Task.await(suspension, 10_000)
      assert %{failure: 0} = Task.await(delivery, 10_000)

      assert ["completed"] = delivery_outcomes(user)
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    end)
  end

  test "a reset mailed as a suspension lands never leaves a working link" do
    for _round <- 1..4 do
      Sandbox.unboxed_run(Repo, fn ->
        user = generate(user_with_password(password: "Password123!"))
        admin = generate(user(role: :admin))
        cleanup([user, admin], [])
        address = to_string(user.email)
        request_reset(address)

        [delivered, suspended] =
          race([
            &deliver_reset_mail/0,
            fn -> Accounts.suspend_user(user, "Spam", actor: admin) end
          ])

        assert %{failure: 0} = delivered
        assert {:ok, _} = suspended
        assert ["completed"] = delivery_outcomes(user)

        receive do
          {:email, %Swoosh.Email{subject: "Reset your password", to: [{"", ^address}]} = email} ->
            assert {:error, _} = reset_password(link_token(email, "Reset password"))
        after
          0 -> :ok
        end
      end)
    end
  end

  test "a reset link is on record, committed, by the time it is mailed" do
    Sandbox.unboxed_run(Repo, fn ->
      user = generate(user_with_password(password: "Password123!"))
      cleanup([user], [])
      address = to_string(user.email)
      mailer = Application.get_env(:huddlz, Huddlz.Mailer)
      on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, mailer) end)
      Application.put_env(:huddlz, Huddlz.Mailer, adapter: RecordProbe, probe: self())

      request_reset(address)
      assert %{success: 1, failure: 0} = deliver_reset_mail()

      assert_received {:on_record_when_mailed,
                       %Swoosh.Email{subject: "Reset your password", to: [{"", ^address}]},
                       [["password_reset", subject, probe_connection]]}

      assert subject == "user?id=" <> user.id
      assert %{rows: [[mailing_connection]]} = Repo.query!("SELECT pg_backend_pid()")
      assert probe_connection != mailing_connection
    end)
  end

  test "a reset asked for in work that is rolled back mails nothing and leaves no job" do
    Sandbox.unboxed_run(Repo, fn ->
      user = generate(user_with_password(password: "Password123!"))
      cleanup([user], [])

      assert {:error, :undone} =
               Repo.transaction(fn ->
                 request_reset(to_string(user.email))
                 Repo.rollback(:undone)
               end)

      assert %{rows: [[0]]} =
               Repo.query!("SELECT count(*) FROM oban_jobs WHERE args->>'user_id' = $1", [user.id])

      assert %{success: 0, failure: 0} = deliver_reset_mail()
      refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    end)
  end

  test "a reset link redeemed while the final approval is uncommitted sets no password" do
    Sandbox.unboxed_run(Repo, fn ->
      {user, original, replacement, final_approval} = change_awaiting_final_approval("redeemed")
      request_reset(original)
      assert %{success: 1, failure: 0} = deliver_reset_mail()

      assert_received {:email,
                       %Swoosh.Email{subject: "Reset your password", to: [{"", ^original}]} =
                         email}

      link = link_token(email, "Reset password")
      parent = self()

      approval =
        held_open(parent, :approved, fn -> EmailChange.approve(final_approval) end)

      assert_receive :approved, 5_000

      redemption =
        Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> reset_password(link) end) end)

      # Long enough for a redemption that does not wait for the approval to finish.
      redeemed = Task.yield(redemption, 500)
      send(approval.pid, :commit)
      assert {:ok, {:ok, _}} = Task.await(approval, 10_000)
      assert {:ok, {:error, _}} = redeemed || {:ok, Task.await(redemption, 10_000)}

      assert to_string(Accounts.get_user!(user.id).email) == replacement
      assert {:ok, %User{}} = sign_in(replacement, "Password123!")
      assert {:error, _} = sign_in(replacement, "Replaced123!")
    end)
  end

  defp change_awaiting_final_approval(label) do
    user = generate(user_with_password(password: "Password123!"))
    original = to_string(user.email)
    replacement = "reset-#{label}-#{user.id}@example.com"
    cleanup([user], [replacement])
    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    Oban.drain_queue(queue: :notifications)
    assert {:ok, _} = EmailChange.approve(token(original))
    {user, original, replacement, token(replacement)}
  end

  # Runs `fun` on its own connection inside a transaction that stays open
  # until the task is told to commit.
  defp held_open(parent, done, fun) do
    Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> until_commit(parent, done, fun) end) end)
  end

  defp until_commit(parent, done, fun) do
    Repo.transaction(fn ->
      result = fun.()
      send(parent, done)

      receive do
        :commit -> result
      after
        5_000 -> flunk("Commit signal was not received")
      end
    end)
  end

  defp request_reset(email) do
    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: email})
    |> Ash.run_action!()
  end

  # What the queue does with a recorded request: mint the link, then mail it.
  defp deliver_reset_mail, do: Oban.drain_queue(queue: :notifications)

  defp delivery_outcomes(user) do
    Repo.query!(
      "SELECT state FROM oban_jobs WHERE worker = $1 AND args->>'user_id' = $2 ORDER BY id",
      [inspect(Huddlz.Accounts.PasswordResetDelivery), user.id]
    ).rows
    |> List.flatten()
  end

  defp sign_in(email, password) do
    User
    |> Ash.Query.for_read(:sign_in_with_password, %{email: email, password: password})
    |> Ash.read_one()
  end

  defp reset_password(token) do
    {:ok, strategy} = AshAuthentication.Info.strategy(User, :password)

    AshAuthentication.Strategy.action(strategy, :reset, %{
      "reset_token" => token,
      "password" => "Replaced123!",
      "password_confirmation" => "Replaced123!"
    })
  end

  defp token(recipient) do
    assert_receive {:email,
                    %Swoosh.Email{
                      subject: "Approve your huddlz email change",
                      to: [{"", ^recipient}]
                    } = email}

    link_token(email, "Review email change")
  end

  defp link_token(email, label) do
    [url] =
      email.html_body
      |> Floki.parse_document!()
      |> Floki.find("a")
      |> Enum.filter(&(Floki.text(&1) == label))
      |> Floki.attribute("href")

    url |> URI.parse() |> Map.fetch!(:path) |> String.split("/") |> List.last()
  end

  defp race(functions) do
    parent = self()

    tasks =
      Enum.map(functions, fn fun ->
        Task.async(fn -> run_when_ready(parent, fun) end)
      end)

    connections =
      Enum.map(tasks, fn task ->
        pid = task.pid
        assert_receive {:ready, ^pid, connection_id}, 5_000
        connection_id
      end)

    assert length(Enum.uniq(connections)) == length(tasks)
    Enum.each(tasks, &send(&1.pid, :go))
    Task.await_many(tasks, 10_000)
  end

  defp run_when_ready(parent, fun) do
    Sandbox.unboxed_run(Repo, fn ->
      %{rows: [[connection_id]]} = Repo.query!("SELECT pg_backend_pid()")
      send(parent, {:ready, self(), connection_id})

      receive do
        :go -> fun.()
      after
        5_000 -> flunk("Start signal was not received")
      end
    end)
  end

  defp cleanup(users, replacements) do
    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        ids = Enum.map(users, & &1.id)
        emails = Enum.map(users, &to_string(&1.email)) ++ replacements

        Repo.query!(
          "DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1) OR args->>'to' = ANY($2)",
          [ids, emails]
        )

        Repo.query!("DELETE FROM tokens WHERE subject = ANY($1)", [
          Enum.map(ids, &("user?id=" <> &1))
        ])

        Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [
          Enum.map(ids, &Ecto.UUID.dump!/1)
        ])
      end)
    end)
  end
end
