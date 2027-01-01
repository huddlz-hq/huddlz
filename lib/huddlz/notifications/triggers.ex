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

  Some triggers go out ahead of a huddl, at times each person chooses. One of
  those is named with its time in minutes: `{:huddl_reminder, 1440}` is the
  reminder a day before, and has switches of its own.

  See `docs/notifications.md` for the full spec and rationale.
  """

  alias Huddlz.Notifications.DateTimeFormatter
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
    huddl_coming_up:
      {:activity, Senders.HuddlComingUp, "Reminder before a huddl I haven't RSVPd to"},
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
    huddl_reminder: {:activity, Senders.HuddlReminder, "Reminder before a huddl I'm going to"},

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
    rsvp_confirmation: :off,
    # They heard about the huddl when it was announced.
    huddl_coming_up: :off
  }

  # Triggers that go out at the times a person chose, and where those are kept.
  @timed %{huddl_coming_up: :coming_up_times, huddl_reminder: :reminder_times}
  @shortest 10
  @longest 4 * 7 * 24 * 60

  @type t :: atom() | {atom(), pos_integer()}

  @doc "Whether a person can choose to hear this many minutes ahead: 10 minutes to 4 weeks."
  defguard is_time_ahead(minutes) when is_integer(minutes) and minutes in @shortest..@longest

  @doc "All trigger entries, keyed by atom."
  @spec all() :: %{atom() => map()}
  def all, do: @triggers

  @doc "Fetch a single trigger entry. Returns `:error` if the trigger is unknown."
  @spec fetch(t()) :: {:ok, map()} | :error
  def fetch({trigger, minutes}) when is_map_key(@timed, trigger) and is_time_ahead(minutes) do
    entry = Map.fetch!(@triggers, trigger)
    label = String.replace(entry.label, "before", "#{DateTimeFormatter.span(minutes)} before")
    {:ok, %{entry | label: label}}
  end

  def fetch(trigger), do: Map.fetch(@triggers, trigger)

  @doc "Fetch a single trigger entry. Raises if the trigger is unknown."
  @spec fetch!(t()) :: map()
  def fetch!(trigger) do
    case fetch(trigger) do
      {:ok, entry} -> entry
      :error -> raise KeyError, key: trigger, term: @triggers
    end
  end

  @doc "The trigger as `user` gets it: once for each time they chose, if it has any."
  @spec chosen(atom(), struct()) :: [t()]
  def chosen(trigger, user) do
    case @timed do
      %{^trigger => times} -> for minutes <- Map.fetch!(user, times), do: {trigger, minutes}
      _ -> [trigger]
    end
  end

  @doc """
  How a trigger behaves on a phone with notifications on:

    * `:always` — sent, with no switch of its own
    * `:on` or `:off` — the person can switch it, and this is where it starts
    * `:never` — email only

  Follows the category unless `@push` says otherwise. Digests have no
  senders yet, so they have nothing to push either.
  """
  @spec push(t()) :: :always | :on | :off | :never
  def push({trigger, _minutes}), do: push(trigger)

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
  The name a trigger is stored under: in `User.notification_preferences` and
  `User.push_preferences`, on inbox rows, and in queued jobs and email links.
  A time is part of the name, as in `"huddl_reminder_24h"`.
  """
  @spec preference_key(t()) :: String.t()
  def preference_key({trigger, minutes}) when rem(minutes, 60) == 0,
    do: "#{trigger}_#{div(minutes, 60)}h"

  def preference_key({trigger, minutes}), do: "#{trigger}_#{minutes}m"
  def preference_key(trigger) when is_atom(trigger), do: Atom.to_string(trigger)

  @doc "The trigger stored under a name, or `:error` when there is none."
  @spec from_key(String.t()) :: {:ok, t()} | :error
  def from_key(key) do
    trigger =
      case Regex.run(~r/^(.+)_(\d{1,5})([hm])$/, key) do
        [_, name, number, "h"] -> {named(name), String.to_integer(number) * 60}
        [_, name, number, "m"] -> {named(name), String.to_integer(number)}
        nil -> named(key)
      end

    with {:ok, _entry} <- fetch(trigger),
         true <- preference_key(trigger) == key and not is_map_key(@timed, trigger) do
      {:ok, trigger}
    else
      _ -> :error
    end
  end

  defp named(name), do: Enum.find(Map.keys(@triggers), &(Atom.to_string(&1) == name))
end
