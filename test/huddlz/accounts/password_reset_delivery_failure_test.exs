defmodule Huddlz.Accounts.PasswordResetDeliveryFailureTest do
  # Swaps the mailer for the whole node, so it cannot run beside other tests.
  use Huddlz.DataCase, async: false

  alias Huddlz.Accounts
  alias Huddlz.Accounts.EmailChange
  alias Huddlz.Accounts.PasswordResetDelivery
  alias Huddlz.Accounts.User

  defmodule RefusingMailer do
    @moduledoc false
    use Swoosh.Adapter

    @impl true
    def deliver(email, config) do
      send(config[:probe], {:refused, email})
      {:error, :mailer_down}
    end
  end

  defmodule LeakingMailer do
    @moduledoc false
    use Swoosh.Adapter

    # A provider error that quotes the message it was given.
    @impl true
    def deliver(email, config) do
      send(config[:probe], {:refused, email})
      {:error, {:rejected, email.html_body}}
    end
  end

  defmodule RaisingMailer do
    @moduledoc false
    use Swoosh.Adapter

    @impl true
    def deliver(email, config) do
      send(config[:probe], {:refused, email})
      raise "could not deliver: " <> email.html_body
    end
  end

  defmodule ThrowingMailer do
    @moduledoc false
    use Swoosh.Adapter

    @impl true
    def deliver(email, config) do
      send(config[:probe], {:refused, email})
      throw({:rejected, email.html_body})
    end
  end

  defmodule ExitingMailer do
    @moduledoc false
    use Swoosh.Adapter

    # What a mailer that hands the message to another process does when that
    # process does not answer: the exit carries the call, message and all.
    @impl true
    def deliver(email, config) do
      send(config[:probe], {:refused, email})
      exit({:timeout, {GenServer, :call, [self(), {:deliver, email}, 5000]}})
    end
  end

  for mailer <- [LeakingMailer, RaisingMailer, ThrowingMailer, ExitingMailer] do
    test "a failed send through #{inspect(mailer)} leaves the link out of the job, the log and the queue's reports" do
      user = generate(user_with_password(password: "Password123!"))
      address = to_string(user.email)
      configured = Application.get_env(:huddlz, Huddlz.Mailer)
      on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, configured) end)
      request_reset(address)
      report_job_failures()

      Application.put_env(:huddlz, Huddlz.Mailer, adapter: unquote(mailer), probe: self())

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
        end)

      assert_received {:refused, refused}
      token = link_token(refused)

      assert_received {:job_failure, reported}
      refute reported =~ token
      refute job_record() =~ token
      assert job_record() =~ "reset_mail_not_sent"
      refute log =~ token
      assert log =~ "A password reset email was not sent"
    end
  end

  test "a link that cannot be put on record fails the same way, and is mailed on a later attempt" do
    user = generate(user_with_password(password: "Password123!"))
    address = to_string(user.email)
    request_reset(address)
    report_job_failures()
    refuse_to_note_links()

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
      end)

    # The database's own words say which link it was; none of them are kept.
    assert_received {:job_failure, reported}
    refute reported =~ "cannot note"
    refute job_record() =~ "cannot note"
    assert job_record() =~ "reset_mail_not_sent"
    refute log =~ "cannot note"
    assert log =~ "A password reset email was not sent"
    assert [0] = stored_links(user)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}

    Huddlz.Repo.query!("DROP TRIGGER refuse_to_note_links ON oban_jobs")
    assert %{success: 1} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert_received {:email, %Swoosh.Email{subject: "Reset your password"} = mailed}
    assert {:ok, _} = reset_password(link_token(mailed))
  end

  test "a retry ends its own earlier link and leaves another request's link working" do
    user = generate(user_with_password(password: "Password123!"))
    address = to_string(user.email)
    configured = Application.get_env(:huddlz, Huddlz.Mailer)
    on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, configured) end)

    # One request is delivered.
    request_reset(address)
    assert %{success: 1} = Oban.drain_queue(queue: :notifications)
    assert_received {:email, %Swoosh.Email{subject: "Reset your password"} = delivered}

    # A second fails once, then gets through.
    request_reset(address)
    Application.put_env(:huddlz, Huddlz.Mailer, adapter: RefusingMailer, probe: self())
    assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
    assert_received {:refused, refused}

    Application.put_env(:huddlz, Huddlz.Mailer, configured)
    assert %{success: 1} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert_received {:email, %Swoosh.Email{subject: "Reset your password"} = retried}

    assert {:error, _} = reset_password(link_token(refused))
    # Either working link resets the password; using one ends the other.
    assert valid_link?(link_token(delivered))
    assert valid_link?(link_token(retried))
  end

  test "a retry mails nothing once the password has changed" do
    user = generate(user_with_password(password: "Password123!"))
    address = to_string(user.email)
    configured = Application.get_env(:huddlz, Huddlz.Mailer)
    on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, configured) end)

    request_reset(address)
    Application.put_env(:huddlz, Huddlz.Mailer, adapter: RefusingMailer, probe: self())
    assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
    assert_received {:refused, _refused}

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

    Application.put_env(:huddlz, Huddlz.Mailer, configured)
    # The password change queues a notice of its own.
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert ["completed"] = delivery_outcomes(user)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
  end

  test "a retry mails nothing once the account has been suspended" do
    user = generate(user_with_password(password: "Password123!"))
    refused = refused_attempt(user)

    admin = generate(user(role: :admin))
    {:ok, _} = Accounts.suspend_user(user, "Spam", actor: admin)

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert ["completed"] = delivery_outcomes(user)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    refute valid_link?(link_token(refused))
  end

  test "a retry mails nothing once the address has changed and come back" do
    user = generate(user_with_password(password: "Password123!"))
    refused = refused_attempt(user)

    move_away_and_back(user)

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert ["completed"] = delivery_outcomes(user)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    refute valid_link?(link_token(refused))
  end

  test "a request still in the queue mails nothing once the address has changed and come back" do
    user = generate(user_with_password(password: "Password123!"))
    request_reset(to_string(user.email))
    hold_delivery(user)

    move_away_and_back(user)

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert ["completed"] = delivery_outcomes(user)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
  end

  test "a send that fails is tried again, and only the link that gets mailed works" do
    user = generate(user_with_password(password: "Password123!"))
    address = to_string(user.email)
    mailer = Application.get_env(:huddlz, Huddlz.Mailer)
    on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, mailer) end)

    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: address})
    |> Ash.run_action!()

    Application.put_env(:huddlz, Huddlz.Mailer, adapter: RefusingMailer, probe: self())
    assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
    assert_received {:refused, %Swoosh.Email{to: [{"", ^address}]} = refused}
    assert ["password_reset", expiry] = stored_row(link_token(refused))

    Application.put_env(:huddlz, Huddlz.Mailer, mailer)
    assert %{success: 1} = Oban.drain_queue(queue: :notifications, with_scheduled: true)

    assert_received {:email,
                     %Swoosh.Email{subject: "Reset your password", to: [{"", ^address}]} = mailed}

    # The refused link's own row is what is revoked, and it still expires
    # when the link would have, so the usual cleanup removes it.
    assert ["revocation", ^expiry] = stored_row(link_token(refused))
    assert {:error, _} = reset_password(link_token(refused))
    assert {:ok, _} = reset_password(link_token(mailed))
  end

  # One attempt at the mail fails and the delivery is left waiting to retry;
  # the mailer works again afterwards.
  defp refused_attempt(user) do
    configured = Application.get_env(:huddlz, Huddlz.Mailer)
    on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, configured) end)

    request_reset(to_string(user.email))
    Application.put_env(:huddlz, Huddlz.Mailer, adapter: RefusingMailer, probe: self())
    assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
    Application.put_env(:huddlz, Huddlz.Mailer, configured)

    assert_received {:refused, refused}
    refused
  end

  # The queue has not got to the delivery yet.
  defp hold_delivery(user) do
    %{num_rows: 1} =
      Huddlz.Repo.query!(
        """
        UPDATE oban_jobs SET state = 'scheduled', scheduled_at = now() + interval '1 hour'
        WHERE worker = $1 AND args->>'user_id' = $2
        """,
        [inspect(PasswordResetDelivery), user.id]
      )
  end

  defp delivery_outcomes(user) do
    Huddlz.Repo.query!(
      "SELECT state FROM oban_jobs WHERE worker = $1 AND args->>'user_id' = $2 ORDER BY id",
      [inspect(PasswordResetDelivery), user.id]
    ).rows
    |> List.flatten()
  end

  defp move_away_and_back(user) do
    original = to_string(user.email)

    user
    |> change_address("elsewhere-#{user.id}@example.com")
    |> change_address(original)
  end

  # A whole email change: asked for, then approved from both inboxes.
  defp change_address(user, replacement) do
    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    Oban.drain_queue(queue: :notifications)

    for inbox <- [to_string(user.email), replacement] do
      assert_received {:email,
                       %Swoosh.Email{
                         subject: "Approve your huddlz email change",
                         to: [{"", ^inbox}]
                       } = approval}

      [_, token] = Regex.run(~r{/email-change/([^\s"'<>]+)}, approval.html_body)
      assert {:ok, _} = EmailChange.approve(token)
    end

    moved = Accounts.get_user!(user.id)
    assert to_string(moved.email) == replacement
    moved
  end

  # Everything the queue reports about a job that failed, as text.
  defp report_job_failures do
    handler = "reset-delivery-failures-#{System.unique_integer([:positive])}"
    probe = self()

    :telemetry.attach(
      handler,
      [:oban, :job, :exception],
      fn _event, measurements, metadata, _config ->
        send(probe, {:job_failure, everything({measurements, metadata})})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  # Everything stored with the delivery jobs, as text.
  defp job_record do
    %{rows: rows} =
      Huddlz.Repo.query!(
        "SELECT args::text, meta::text, errors::text FROM oban_jobs WHERE worker = $1",
        [inspect(PasswordResetDelivery)]
      )

    everything(rows)
  end

  defp everything(term), do: inspect(term, limit: :infinity, printable_limit: :infinity)

  # The step after a link is stored, noting it on the job, fails. The
  # trigger lives in the test's transaction and goes with it.
  defp refuse_to_note_links do
    Huddlz.Repo.query!("""
    CREATE FUNCTION pg_temp.refuse_to_note_links() RETURNS trigger AS $$
    BEGIN
      RAISE EXCEPTION 'cannot note %', NEW.meta;
    END
    $$ LANGUAGE plpgsql
    """)

    Huddlz.Repo.query!("""
    CREATE TRIGGER refuse_to_note_links BEFORE UPDATE OF meta ON oban_jobs
    FOR EACH ROW WHEN (NEW.meta ? 'link' AND NEW.meta IS DISTINCT FROM OLD.meta)
    EXECUTE FUNCTION pg_temp.refuse_to_note_links()
    """)
  end

  defp stored_links(user) do
    Huddlz.Repo.query!(
      "SELECT count(*) FROM tokens WHERE subject = $1 AND purpose = 'password_reset'",
      ["user?id=" <> user.id]
    ).rows
    |> List.flatten()
  end

  defp request_reset(address) do
    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: address})
    |> Ash.run_action!()
  end

  # Still verifies and is still stored: what redeeming it would check first.
  defp valid_link?(token) do
    match?({:ok, _claims, _resource}, AshAuthentication.Jwt.verify(token, User))
  end

  defp reset_password(token) do
    {:ok, strategy} = AshAuthentication.Info.strategy(User, :password)

    AshAuthentication.Strategy.action(strategy, :reset, %{
      "reset_token" => token,
      "password" => "Replaced123!",
      "password_confirmation" => "Replaced123!"
    })
  end

  defp stored_row(token) do
    {:ok, %{"jti" => jti}} = AshAuthentication.Jwt.peek(token)

    %{rows: [row]} =
      Huddlz.Repo.query!("SELECT purpose, expires_at FROM tokens WHERE jti = $1", [jti])

    row
  end

  defp link_token(email) do
    [_, token] = Regex.run(~r{/reset/([^\s"'<>]+)}, email.html_body)
    token
  end
end
