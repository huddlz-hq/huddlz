defmodule Huddlz.Accounts.MailboxTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport
  alias Huddlz.Accounts.Mailbox

  test "spellings that reach one inbox read the same" do
    for {address, inbox} <- [
          {"Maya@Example.com", "maya@example.com"},
          {"maya+huddlz@example.com", "maya@example.com"},
          {"maya+a+b@example.com", "maya@example.com"},
          {"m.a.y.a+huddlz@gmail.com", "maya@gmail.com"},
          {"maya@googlemail.com", "maya@gmail.com"},
          {Ash.CiString.new("MAYA+x@example.com"), "maya@example.com"}
        ] do
      assert Mailbox.of(address) == inbox
    end
  end

  test "dots and a leading plus are part of the name where providers treat them so" do
    assert Mailbox.of("m.aya@example.com") == "m.aya@example.com"
    assert Mailbox.of("+maya@example.com") == "+maya@example.com"
  end

  describe "hold/2" do
    test "holds the inbox of an account deleted before its report, if it was theirs" do
      for confirmed_at <- [DateTime.utc_now(), nil] do
        before = generate(user(confirmed_at: confirmed_at))
        deleted = Ash.Seed.update!(before, %{email: "deleted-#{before.id}@deleted.invalid"})

        assert :ok = Mailbox.hold(deleted, before)
        held = if confirmed_at, do: Mailbox.fingerprint(before.email)
        assert held_inbox(before) == held
      end
    end
  end

  describe "forget_released/0" do
    test "lets go of an inbox once every report on it has expired" do
      now = DateTime.utc_now()
      handled = deleted_with_report(%{handled_at: now})
      expired = deleted_with_report(%{expires_at: DateTime.add(now, -1, :day)})

      suspended = deleted_with_report(%{expires_at: DateTime.add(now, -1, :day)})
      Ash.Seed.update!(suspended, %{suspended_at: now})

      assert :ok = Mailbox.forget_released()

      # A handled report can be reopened until it expires.
      assert held_inbox(handled)
      assert held_inbox(suspended)
      refute held_inbox(expired)
    end
  end

  defp deleted_with_report(report) do
    user = generate(user())

    Ash.Seed.seed!(
      AccountReport,
      Map.merge(
        %{
          reported_user_id: user.id,
          reporter_id: generate(user()).id,
          reason: :spam,
          expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
        },
        report
      )
    )

    Ash.Seed.update!(user, %{
      deleted_at: DateTime.utc_now(),
      held_inbox: Mailbox.fingerprint(user.email)
    })
  end

  defp held_inbox(user), do: Accounts.get_user!(user.id, authorize?: false).held_inbox
end
