defmodule Huddlz.Notifications.Triggers do
  @moduledoc """
  Registry of every notification trigger the system knows about.

  Each entry is keyed by a trigger atom (e.g. `:password_changed`) and stores:

    * `:category` — `:transactional`, `:activity`, or `:digest`
    * `:sender` — the module implementing `Huddlz.Notifications.Sender` for
      this trigger. Some senders may not exist yet at compile time; they ship
      in their respective phase issues. The registry references them by
      module atom regardless.
    * `:default` — the boolean preference value used when the user has not
      explicitly opted in or out.
    * `:label` — human-readable label used by the settings page UI.
    * `:push` — how the trigger behaves on a phone, when it differs from what
      its category implies. See `push/1`.

  See `docs/notifications.md` for the full spec and rationale.
  """

  alias Huddlz.Notifications.Senders

  @triggers %{
    # A — Authentication & account
    password_changed: %{
      category: :transactional,
      sender: Senders.PasswordChanged,
      default: true,
      label: "Password changed",
      # A new password signs every phone out, so none is left to tell.
      push: :never
    },
    email_changed: %{
      category: :transactional,
      sender: Senders.EmailChanged,
      default: true,
      label: "Email address changed",
      push: :never
    },
    account_suspended: %{
      category: :transactional,
      sender: Senders.AccountSuspended,
      default: true,
      label: "Your account was suspended",
      push: :never
    },
    account_role_changed: %{
      category: :activity,
      sender: Senders.AccountRoleChanged,
      default: true,
      label: "Your account role changed"
    },

    # B — Group membership
    group_member_joined: %{
      category: :activity,
      sender: Senders.GroupMemberJoined,
      default: true,
      label: "Someone joined a group I organize"
    },
    group_member_added: %{
      category: :activity,
      sender: Senders.GroupMemberAdded,
      default: true,
      label: "I was added to a group"
    },
    group_invitation: %{
      category: :activity,
      sender: Senders.GroupInvitation,
      default: true,
      label: "I was invited to a group"
    },
    group_join_suggestion: %{
      category: :activity,
      sender: Senders.GroupJoinSuggestion,
      default: true,
      label: "Suggestion to join a group I've dropped in on",
      # Apple asks for an explicit opt-in before a push that promotes something.
      push: :off
    },
    group_member_removed: %{
      category: :transactional,
      sender: Senders.GroupMemberRemoved,
      default: true,
      label: "I was removed from a group"
    },
    group_role_changed: %{
      category: :activity,
      sender: Senders.GroupRoleChanged,
      default: true,
      label: "Your group role changed"
    },
    group_archived: %{
      category: :transactional,
      sender: Senders.GroupArchived,
      default: true,
      label: "A group I belong to was archived"
    },
    group_ownership_transferred: %{
      category: :transactional,
      sender: Senders.GroupOwnershipTransferred,
      default: true,
      label: "Group ownership transferred"
    },
    social_connection_stopped: %{
      category: :transactional,
      sender: Senders.SocialConnectionStopped,
      default: true,
      label: "A social connection of a group I own stopped posting"
    },

    # C — Huddl lifecycle
    huddl_new: %{
      category: :activity,
      sender: Senders.HuddlNew,
      default: true,
      label: "New huddl scheduled in a group I'm in"
    },
    huddl_updated: %{
      category: :activity,
      sender: Senders.HuddlUpdated,
      default: true,
      label: "A huddl I'm RSVPd to was updated"
    },
    huddl_cancelled: %{
      category: :transactional,
      sender: Senders.HuddlCancelled,
      default: true,
      label: "A huddl I'm RSVPd to was cancelled"
    },
    huddl_series_updated: %{
      category: :activity,
      sender: Senders.HuddlSeriesUpdated,
      default: true,
      label: "A recurring huddl series I'm in was updated"
    },
    recurring_huddl_generation_failed: %{
      category: :transactional,
      sender: Senders.RecurringHuddlGenerationFailed,
      default: true,
      label: "Recurring huddl dates need attention"
    },

    # D — Huddl reminders
    huddl_reminder_24h: %{
      category: :activity,
      sender: Senders.HuddlReminder24h,
      default: true,
      label: "24-hour reminder for a huddl I'm RSVPd to"
    },
    huddl_reminder_1h: %{
      category: :activity,
      sender: Senders.HuddlReminder1h,
      default: true,
      label: "1-hour reminder for a huddl I'm RSVPd to"
    },

    # E — RSVPs
    rsvp_received: %{
      category: :activity,
      sender: Senders.RsvpReceived,
      default: true,
      label: "Someone RSVPd to a huddl I organize"
    },
    rsvp_cancelled: %{
      category: :activity,
      sender: Senders.RsvpCancelled,
      default: true,
      label: "Someone cancelled an RSVP to a huddl I organize"
    },
    rsvp_confirmation: %{
      category: :activity,
      sender: Senders.RsvpConfirmation,
      default: true,
      label: "Confirmation when I RSVP to a huddl",
      # The phone the RSVP was made on already said so.
      push: :off
    },
    waitlist_promoted: %{
      category: :transactional,
      sender: Senders.WaitlistPromoted,
      default: true,
      label: "I was promoted from a huddl waitlist to attending"
    },

    # F — Digests (deferred, default OFF)
    weekly_digest: %{
      category: :digest,
      sender: Senders.WeeklyDigest,
      default: false,
      label: "Weekly digest of upcoming huddlz"
    },
    reactivation_nudge: %{
      category: :digest,
      sender: Senders.ReactivationNudge,
      default: false,
      label: "Re-engagement email after long absence"
    }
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

  Follows the category unless the entry says otherwise. Digests have no
  senders yet, so they have nothing to push either.
  """
  @spec push(atom()) :: :always | :on | :off | :never
  def push(trigger) do
    case fetch!(trigger) do
      %{push: push} -> push
      %{category: :transactional} -> :always
      %{category: :activity} -> :on
      %{category: :digest} -> :never
    end
  end

  @doc "Trigger entries whose `push/1` is one of `modes`, keyed by atom."
  @spec by_push([atom()]) :: %{atom() => map()}
  def by_push(modes),
    do: Map.filter(@triggers, fn {trigger, _entry} -> push(trigger) in modes end)

  @doc "All trigger entries in a given category."
  @spec by_category(:transactional | :activity | :digest) :: %{atom() => map()}
  def by_category(category) do
    @triggers
    |> Enum.filter(fn {_atom, entry} -> entry.category == category end)
    |> Map.new()
  end

  @doc """
  The string key used in `User.notification_preferences` and
  `User.push_preferences` for this trigger.

  JSONB keys come back from postgres as strings, so we store and look up with
  the string form.
  """
  @spec preference_key(atom()) :: String.t()
  def preference_key(trigger) when is_atom(trigger), do: Atom.to_string(trigger)
end
