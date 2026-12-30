defmodule Huddlz.NotificationsTest do
  use Huddlz.DataCase, async: false
  import Swoosh.TestAssertions

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications

  defmodule FailingMailerAdapter do
    use Swoosh.Adapter

    def deliver(_email, _config), do: {:error, :smtp_unavailable}
  end

  describe "deliver_now/3 with a real sender" do
    test "sends for a transactional trigger with the live PasswordChanged sender" do
      user = generate(user(confirmed_at: DateTime.utc_now()))
      assert :sent == Notifications.deliver_now(user, :password_changed, %{})

      assert_email_sent(fn email ->
        email.subject == "Your huddlz password was changed" and
          email.to == [{"", to_string(user.email)}]
      end)
    end

    test "returns the mailer error when delivery fails" do
      original_config = Application.get_env(:huddlz, Huddlz.Mailer)

      on_exit(fn ->
        if original_config do
          Application.put_env(:huddlz, Huddlz.Mailer, original_config)
        else
          Application.delete_env(:huddlz, Huddlz.Mailer)
        end
      end)

      Application.put_env(:huddlz, Huddlz.Mailer, adapter: FailingMailerAdapter)

      user = generate(user(confirmed_at: DateTime.utc_now()))

      assert {:error, :smtp_unavailable} ==
               Notifications.deliver_now(user, :password_changed, %{})

      refute_email_sent()
    end

    test "skips when the user has opted out of an activity trigger" do
      user = generate_user_with_prefs(%{"rsvp_received" => false})
      assert :skipped == Notifications.deliver_now(user, :rsvp_received, %{})
      refute_email_sent()
    end

    test "skips activity triggers for unconfirmed users" do
      user = generate(user(confirmed_at: nil))
      assert :skipped == Notifications.deliver_now(user, :rsvp_received, %{})
      refute_email_sent()
    end

    test "raises a clear error when the registered sender isn't implemented" do
      # :weekly_digest is registered with a sender module (Senders.WeeklyDigest)
      # that doesn't exist yet — F-series digests are deferred to v2. With
      # the trigger enabled and the user eligible, deliver_now/3 must surface
      # this loudly rather than producing an UndefinedFunctionError.
      user = generate_user_with_prefs(%{"weekly_digest" => true})

      assert_raise ArgumentError, ~r/not yet implemented/, fn ->
        Notifications.deliver_now(user, :weekly_digest, %{})
      end

      refute_email_sent()
    end
  end

  describe "should_deliver?/3" do
    test "transactional category always sends to a confirmed user" do
      user = generate(user())
      entry = transactional()
      assert Notifications.should_deliver?(user, :anything, entry)
    end

    test "transactional ignores the user's preferences" do
      user = generate_user_with_prefs(%{"password_changed" => false})
      entry = transactional()
      assert Notifications.should_deliver?(user, :password_changed, entry)
    end

    test "activity with default true and no preference sends" do
      user = generate(user())
      entry = activity(default: true)
      assert Notifications.should_deliver?(user, :rsvp_received, entry)
    end

    test "activity with default true sends when explicitly enabled" do
      user = generate_user_with_prefs(%{"rsvp_received" => true})
      entry = activity(default: true)
      assert Notifications.should_deliver?(user, :rsvp_received, entry)
    end

    test "activity skips when explicitly disabled" do
      user = generate_user_with_prefs(%{"rsvp_received" => false})
      entry = activity(default: true)
      refute Notifications.should_deliver?(user, :rsvp_received, entry)
    end

    test "digest with default false and no preference is skipped" do
      user = generate(user())
      entry = digest(default: false)
      refute Notifications.should_deliver?(user, :weekly_digest, entry)
    end

    test "digest sends when the user has opted in" do
      user = generate_user_with_prefs(%{"weekly_digest" => true})
      entry = digest(default: false)
      assert Notifications.should_deliver?(user, :weekly_digest, entry)
    end

    test "garbage value in the preferences map falls back to the default" do
      # Model legacy data directly: the update action now rejects this value.
      user = %{generate(user()) | notification_preferences: %{"rsvp_received" => "yes"}}
      entry = activity(default: true)
      assert Notifications.should_deliver?(user, :rsvp_received, entry)
    end

    test "unconfirmed users still receive transactional security emails" do
      user = generate(user(confirmed_at: nil))
      entry = transactional()
      assert Notifications.should_deliver?(user, :password_changed, entry)
    end

    test "what's for huddlz staff waits for a confirmed address, transactional or not" do
      entry = transactional()
      assert Notifications.should_deliver?(generate(user(role: :admin)), :words_held, entry)

      unconfirmed = generate(user(role: :admin, confirmed_at: nil))
      refute Notifications.should_deliver?(unconfirmed, :words_held, entry)
    end

    test "unconfirmed users skip activity and digest categories" do
      user = generate(user(confirmed_at: nil))
      refute Notifications.should_deliver?(user, :rsvp_received, activity(default: true))
      refute Notifications.should_deliver?(user, :weekly_digest, digest(default: false))
    end

    test "non-User input returns false" do
      refute Notifications.should_deliver?(nil, :anything, transactional())
      refute Notifications.should_deliver?(%{not_a: "user"}, :anything, transactional())
    end
  end

  describe "preference_for/2" do
    test "returns the registry default when no explicit preference is set" do
      user = generate(user())
      # :rsvp_received is registered with default: true
      assert Notifications.preference_for(user, :rsvp_received) == true
      # :weekly_digest is registered with default: false
      assert Notifications.preference_for(user, :weekly_digest) == false
    end

    test "returns the explicit preference when set" do
      user = generate_user_with_prefs(%{"rsvp_received" => false, "weekly_digest" => true})
      assert Notifications.preference_for(user, :rsvp_received) == false
      assert Notifications.preference_for(user, :weekly_digest) == true
    end

    test "falls back to the default when the stored value is non-boolean" do
      # Model legacy data directly: the update action now rejects this value.
      user = %{generate(user()) | notification_preferences: %{"rsvp_received" => "yes"}}
      assert Notifications.preference_for(user, :rsvp_received) == true
    end
  end

  defp transactional, do: %{category: :transactional, default: true}
  defp activity(default: default), do: %{category: :activity, default: default}
  defp digest(default: default), do: %{category: :digest, default: default}

  defp generate_user_with_prefs(prefs) do
    user = generate(user())

    {:ok, updated} =
      user
      |> Ash.Changeset.for_update(
        :update_notification_preferences,
        %{preferences: prefs},
        actor: user
      )
      |> Ash.update()

    %User{} = updated
  end
end
