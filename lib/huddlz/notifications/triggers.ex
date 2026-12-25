defmodule Huddlz.Notifications.Triggers do
  @moduledoc """
  Registry of every notification trigger the system knows about.

  Each entry is keyed by a trigger atom (e.g. `:password_changed`) and stores:

    * `:category` — `:transactional`, `:activity`, or `:digest`
    * `:label` — human-readable label used by the settings page UI.
    * `:sender` — the module implementing `Huddlz.Notifications.Sender` for
      this trigger, named after it. Digest senders do not exist yet; they ship
      in their respective phase issues.
    * `:default` — the boolean preference value used when the user has not
      explicitly opted in or out. Digests are off until asked for.

  See `docs/notifications.md` for the full spec and rationale.
  """

  alias Huddlz.Notifications.Senders

  @registry [
    # A — Authentication & account
    password_changed: {:transactional, "Password changed"},
    email_changed: {:transactional, "Email address changed"},
    account_suspended: {:transactional, "Your account was suspended"},
    account_role_changed: {:activity, "Your account role changed"},

    # B — Group membership
    group_member_joined: {:activity, "Someone joined a group I organize"},
    group_member_added: {:activity, "I was added to a group"},
    group_invitation: {:activity, "I was invited to a group"},
    group_join_suggestion: {:activity, "Suggestion to join a group I've dropped in on"},
    group_member_removed: {:transactional, "I was removed from a group"},
    group_role_changed: {:activity, "Your group role changed"},
    group_archived: {:transactional, "A group I belong to was archived"},
    group_ownership_transferred: {:transactional, "Group ownership transferred"},
    social_connection_stopped:
      {:transactional, "A social connection of a group I own stopped posting"},

    # C — Huddl lifecycle
    huddl_new: {:activity, "New huddl scheduled in a group I'm in"},
    huddl_updated: {:activity, "A huddl I'm RSVPd to was updated"},
    huddl_cancelled: {:transactional, "A huddl I'm RSVPd to was cancelled"},
    huddl_series_updated: {:activity, "A recurring huddl series I'm in was updated"},
    recurring_huddl_generation_failed: {:transactional, "Recurring huddl dates need attention"},

    # D — Huddl reminders
    huddl_reminder_24h: {:activity, "24-hour reminder for a huddl I'm RSVPd to"},
    huddl_reminder_1h: {:activity, "1-hour reminder for a huddl I'm RSVPd to"},

    # E — RSVPs
    rsvp_received: {:activity, "Someone RSVPd to a huddl I organize"},
    rsvp_cancelled: {:activity, "Someone cancelled an RSVP to a huddl I organize"},
    rsvp_confirmation: {:activity, "Confirmation when I RSVP to a huddl"},
    waitlist_promoted: {:transactional, "I was promoted from a huddl waitlist to attending"},

    # F — Digests (deferred, default OFF)
    weekly_digest: {:digest, "Weekly digest of upcoming huddlz"},
    reactivation_nudge: {:digest, "Re-engagement email after long absence"}
  ]

  @triggers Map.new(@registry, fn {trigger, {category, label}} ->
              sender = Module.concat(Senders, Macro.camelize(to_string(trigger)))

              {trigger,
               %{category: category, sender: sender, default: category != :digest, label: label}}
            end)

  @doc "All trigger entries, keyed by atom."
  @spec all() :: %{atom() => map()}
  def all, do: @triggers

  @doc "Fetch a single trigger entry. Returns `:error` if the trigger is unknown."
  @spec fetch(atom()) :: {:ok, map()} | :error
  def fetch(trigger), do: Map.fetch(@triggers, trigger)

  @doc "Fetch a single trigger entry. Raises if the trigger is unknown."
  @spec fetch!(atom()) :: map()
  def fetch!(trigger), do: Map.fetch!(@triggers, trigger)

  @doc "All trigger entries in a given category."
  @spec by_category(:transactional | :activity | :digest) :: %{atom() => map()}
  def by_category(category) do
    @triggers
    |> Enum.filter(fn {_atom, entry} -> entry.category == category end)
    |> Map.new()
  end

  @doc """
  The string key used in `User.notification_preferences` for this trigger.

  JSONB keys come back from postgres as strings, so we store and look up with
  the string form.
  """
  @spec preference_key(atom()) :: String.t()
  def preference_key(trigger) when is_atom(trigger), do: Atom.to_string(trigger)
end
