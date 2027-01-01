defmodule Huddlz.Notifications.Triggers do
  @moduledoc """
  Registry of every notification trigger the system knows about.

  Each entry is keyed by a trigger atom (e.g. `:password_changed`) and stores:

    * `:category` — `:transactional`, `:activity`, `:digest`, or `:inbox` for what
      only ever shows in the inbox
    * `:label` — human-readable label used by the settings page UI.
    * `:sender` — the module implementing `Huddlz.Notifications.Sender` for
      this trigger. Digest senders do not exist yet; they ship in their
      respective phase issues. An `:inbox` trigger has none.
    * `:default` — the boolean preference value used when the user has not
      explicitly opted in or out. Digests are off until asked for.

  See `docs/notifications.md` for the full spec and rationale.
  """

  alias Huddlz.Notifications.Senders

  @registry [
    # A — Authentication & account
    password_changed: {:transactional, Senders.PasswordChanged, "Password changed"},
    email_changed: {:transactional, Senders.EmailChanged, "Email address changed"},
    account_suspended: {:transactional, Senders.AccountSuspended, "Your account was suspended"},
    account_role_changed: {:activity, Senders.AccountRoleChanged, "Your account role changed"},

    # B — Group membership
    group_member_joined:
      {:activity, Senders.GroupMemberJoined, "Someone joined a group I organize"},
    group_member_added: {:activity, Senders.GroupMemberAdded, "I was added to a group"},
    group_invitation: {:activity, Senders.GroupInvitation, "I was invited to a group"},
    group_join_suggestion:
      {:activity, Senders.GroupJoinSuggestion, "Suggestion to join a group I've dropped in on"},
    group_member_removed:
      {:transactional, Senders.GroupMemberRemoved, "I was removed from a group"},
    group_role_changed: {:activity, Senders.GroupRoleChanged, "Your group role changed"},
    group_archived: {:transactional, Senders.GroupArchived, "A group I belong to was archived"},
    group_ownership_transferred:
      {:transactional, Senders.GroupOwnershipTransferred, "Group ownership transferred"},
    social_connection_stopped:
      {:transactional, Senders.SocialConnectionStopped,
       "A social connection of a group I own stopped posting"},

    # C — Huddl lifecycle
    huddl_new: {:activity, Senders.HuddlNew, "New huddl scheduled in a group I'm in"},
    huddl_updated:
      {:activity, Senders.HuddlUpdated, "A huddl I'm going to or waiting for was updated"},
    huddl_cancelled:
      {:transactional, Senders.HuddlCancelled,
       "A huddl I'm going to or waiting for was cancelled"},
    huddl_series_updated:
      {:activity, Senders.HuddlSeriesUpdated, "A recurring huddl series I'm in was updated"},
    recurring_huddl_generation_failed:
      {:transactional, Senders.RecurringHuddlGenerationFailed,
       "Recurring huddl dates need attention"},
    organizer_update:
      {:activity, Senders.OrganizerUpdate,
       "An organizer sent an update about a huddl I'm going to"},
    chat_messages: {:inbox, nil, "New messages in a huddl's chat"},
    message_reported:
      {:activity, Senders.MessageReported,
       "Someone reported a message in the chat of a huddl I organize"},

    # D — Huddl reminders
    huddl_reminder_24h:
      {:activity, Senders.HuddlReminder24h, "24-hour reminder for a huddl I'm going to"},
    huddl_reminder_1h:
      {:activity, Senders.HuddlReminder1h, "1-hour reminder for a huddl I'm going to"},

    # E — RSVPs
    rsvp_received: {:activity, Senders.RsvpReceived, "Someone RSVPd to a huddl I organize"},
    rsvp_cancelled:
      {:activity, Senders.RsvpCancelled, "Someone cancelled an RSVP to a huddl I organize"},
    rsvp_confirmation:
      {:activity, Senders.RsvpConfirmation, "Confirmation when I RSVP to a huddl"},
    waitlist_promoted:
      {:transactional, Senders.WaitlistPromoted,
       "I was promoted from a huddl waitlist to attending"},
    spot_released:
      {:transactional, Senders.SpotReleased, "I lost my spot because a huddl became members only"},

    # F — Digests (deferred, default OFF)
    weekly_digest: {:digest, Senders.WeeklyDigest, "Weekly digest of upcoming huddlz"},
    reactivation_nudge:
      {:digest, Senders.ReactivationNudge, "Re-engagement email after long absence"},

    # G — huddlz staff
    words_held:
      {:transactional, Senders.WordsHeld, "Someone's words were held for me to look at"},
    account_reported: {:transactional, Senders.AccountReported, "Someone reported an account"}
  ]

  # Only administrators ever get these, so only they are told about them.
  @staff [:words_held, :account_reported]

  @triggers Map.new(@registry, fn {trigger, {category, sender, label}} ->
              {trigger,
               %{category: category, sender: sender, default: category != :digest, label: label}}
            end)

  # How a category's triggers behave on a phone, and the ones that differ.
  @push_by_category %{transactional: :always, activity: :on, digest: :never, inbox: :never}
  @push %{
    # A new password signs every phone out, so none is left to tell.
    password_changed: :never,
    email_changed: :never,
    account_suspended: :never,
    # Apple asks for an explicit opt-in before a push that promotes something.
    group_join_suggestion: :off,
    # The phone the RSVP was made on already said so.
    rsvp_confirmation: :off
  }

  @doc "All trigger entries, keyed by atom."
  @spec all() :: %{atom() => map()}
  def all, do: @triggers

  @doc "Fetch a single trigger entry. Returns `:error` if the trigger is unknown."
  @spec fetch(atom()) :: {:ok, map()} | :error
  def fetch(trigger), do: Map.fetch(@triggers, trigger)

  @doc "Fetch a single trigger entry. Raises if the trigger is unknown."
  @spec fetch!(atom()) :: map()
  def fetch!(trigger), do: Map.fetch!(@triggers, trigger)

  @doc """
  How a trigger behaves on a phone with notifications on:

    * `:always` — sent, with no switch of its own
    * `:on` or `:off` — the person can switch it, and this is where it starts
    * `:never` — email only

  Follows the category unless `@push` says otherwise. Digests have no
  senders yet, so they have nothing to push either.
  """
  @spec push(atom()) :: :always | :on | :off | :never
  def push(trigger) do
    %{category: category} = fetch!(trigger)
    Map.get(@push, trigger, @push_by_category[category])
  end

  @doc "Trigger entries whose `push/1` is one of `modes`, keyed by atom."
  @spec by_push([atom()]) :: %{atom() => map()}
  def by_push(modes),
    do: Map.filter(@triggers, fn {trigger, _entry} -> push(trigger) in modes end)

  @doc "All trigger entries in a given category."
  @spec by_category(:transactional | :activity | :digest | :inbox) :: %{atom() => map()}
  def by_category(category) do
    @triggers
    |> Enum.filter(fn {_atom, entry} -> entry.category == category end)
    |> Map.new()
  end

  @doc "Whether a trigger is only ever for administrators."
  @spec for_staff?(atom()) :: boolean()
  def for_staff?(trigger), do: trigger in @staff

  @doc """
  The string key used in `User.notification_preferences` and
  `User.push_preferences` for this trigger.

  JSONB keys come back from postgres as strings, so we store and look up with
  the string form.
  """
  @spec preference_key(atom()) :: String.t()
  def preference_key(trigger) when is_atom(trigger), do: Atom.to_string(trigger)
end
