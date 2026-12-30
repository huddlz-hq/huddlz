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

  describe "deleting an account whose words are being read" do
    test "keeps its inbox, if it was theirs, in case a report comes of them" do
      password = Bcrypt.hash_pwd_salt("Password123!")

      now = DateTime.utc_now()

      # A mark that has run out was left by a server that was cut off.
      for {confirmed_at, until, held} <- [
            {now, DateTime.add(now, 60), true},
            {nil, DateTime.add(now, 60), false},
            {now, DateTime.add(now, -1), false}
          ] do
        user =
          Ash.Seed.update!(generate(user()), %{
            confirmed_at: confirmed_at,
            hashed_password: password
          })

        reading = Accounts.start_reading!(user.id, "words", authorize?: false)
        Ash.Seed.update!(reading, %{until: until})
        Accounts.delete_account!(user, "Password123!", actor: user)

        assert is_binary(held_inbox(user)) == held
        refute Mailbox.barred?(user.email)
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
