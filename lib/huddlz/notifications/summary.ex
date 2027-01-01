defmodule Huddlz.Notifications.Summary do
  @moduledoc """
  Builds in-app feed copy for a triggered notification.

  Returns `%{title, description, source_url}` from a trigger atom plus its
  payload. The Updates tab on `/me` renders one card per Notification row,
  using these fields directly.

  Phrasing rule: tense-agnostic, action-oriented. The card already shows a
  relative timestamp ("2 days ago"); titles must read cleanly long after
  the moment they fired. Avoid first-person-present ("you're going") and
  time-relative words ("tomorrow", "in 5 minutes", "now").
  """

  alias Huddlz.Notifications.DateTimeFormatter
  alias Huddlz.Notifications.Senders.ChangedFields
  alias Huddlz.Notifications.Triggers

  @schedule_fields ["starts_at", "ends_at", "schedule"]

  @type result :: %{
          title: String.t(),
          description: String.t() | nil,
          source_url: String.t() | nil
        }

  @spec summarize(Triggers.t(), map()) :: result()
  def summarize(trigger, payload) when is_map(payload) do
    %{
      title: title(trigger, payload),
      description: description(trigger, payload),
      source_url: source_url(trigger, payload)
    }
  end

  # ─── Titles ────────────────────────────────────────────────────────────

  # Authentication / account
  defp title(:password_changed, _), do: "Password changed"
  defp title(:account_suspended, _), do: "Account suspended"
  defp title(:account_role_changed, %{"new_role" => role}), do: "Account role changed to #{role}"
  defp title(:account_role_changed, _), do: "Account role changed"

  defp title(:sticker_earned, %{"stickers" => [name]}), do: "New sticker: #{name}"
  defp title(:sticker_earned, %{"stickers" => names}), do: "#{length(names)} new stickers"
  defp title(:sticker_earned, _), do: "New stickers"

  # Group membership
  defp title(:group_member_joined, %{"joiner_display_name" => name, "group_name" => group}),
    do: "#{name} joined #{group}"

  defp title(:group_member_added, %{"group_name" => group}), do: "Added to #{group}"

  defp title(:group_invitation, %{
         "group_name" => group,
         "role" => "organizer",
         "previous_role" => "member"
       }),
       do: "Your invitation to #{group} now offers the organizer role"

  defp title(:group_invitation, %{"group_name" => group}), do: "Invitation to #{group}"

  defp title(:group_join_suggestion, %{"group_name" => group}),
    do: "Join #{group} to hear about their next huddlz"

  defp title(:group_member_removed, %{"group_name" => group}), do: "Removed from #{group}"
  defp title(:group_role_changed, %{"group_name" => group}), do: "Role changed in #{group}"

  defp title(:group_archived, %{"group_name" => group, "archived_at" => _}),
    do: "Archived: #{group}"

  defp title(:group_archived, %{"group_name" => group}), do: "Deleted: #{group}"

  defp title(:group_ownership_transferred, %{"group_name" => group, "role" => "previous_owner"}),
    do: "Ownership transferred: #{group}"

  defp title(:group_ownership_transferred, %{"group_name" => group}),
    do: "You're now the owner of #{group}"

  defp title(:social_connection_stopped, %{"channel_name" => channel}),
    do: "Posts to #{channel} have stopped"

  # Huddl lifecycle
  defp title(:huddl_new, %{"more_dates" => 1, "group_name" => group, "huddl_title" => huddl}),
    do: "1 more date in #{group}: #{huddl}"

  defp title(:huddl_new, %{"more_dates" => count, "group_name" => group, "huddl_title" => huddl}),
    do: "#{count} more dates in #{group}: #{huddl}"

  defp title(:huddl_new, %{"group_name" => group, "huddl_title" => huddl}),
    do: "New in #{group}: #{huddl}"

  defp title(:huddl_updated, %{"huddl_title" => huddl}), do: "Updated: #{huddl}"
  defp title(:huddl_cancelled, %{"huddl_title" => huddl}), do: "Cancelled: #{huddl}"

  defp title(:huddl_series_updated, %{"huddl_title" => huddl}),
    do: "Series updated: #{huddl}"

  defp title(:recurring_huddl_generation_failed, %{"huddl_title" => huddl}),
    do: "Recurring dates need attention: #{huddl}"

  defp title(:organizer_update, %{"huddl_title" => huddl, "author_name" => author}),
    do: "#{huddl}: update from #{author}"

  defp title(:chat_messages, %{"huddl_title" => huddl}), do: "New messages in the chat: #{huddl}"
  defp title(:message_reported, %{"huddl_title" => huddl}), do: "A message was reported: #{huddl}"

  # Reminders
  defp title({:huddl_reminder, minutes}, %{"huddl_title" => huddl}),
    do: "Reminder: #{huddl} (#{DateTimeFormatter.span(minutes)} before)"

  defp title({:huddl_coming_up, _minutes}, %{"group_name" => group, "huddl_title" => huddl}),
    do: "Coming up in #{group}: #{huddl}"

  # RSVPs
  defp title(:rsvp_received, %{"huddl_title" => huddl, "rsvper_display_name" => name}),
    do: "#{name} RSVPed to #{huddl}"

  defp title(:rsvp_received, %{"huddl_title" => huddl}), do: "New RSVP: #{huddl}"

  defp title(:rsvp_cancelled, %{"huddl_title" => huddl, "rsvper_display_name" => name}),
    do: "#{name} cancelled their RSVP to #{huddl}"

  defp title(:rsvp_cancelled, %{"huddl_title" => huddl}), do: "RSVP cancelled: #{huddl}"

  defp title(:rsvp_confirmation, %{"huddl_title" => huddl}),
    do: "RSVP confirmed: #{huddl}"

  defp title(:waitlist_promoted, %{"huddl_title" => huddl}),
    do: "Waitlist promoted: #{huddl}"

  defp title(:spot_released, %{"closed_huddl" => huddl}), do: "Your spot was released: #{huddl}"

  # Digests
  defp title(:weekly_digest, _), do: "Weekly digest"
  defp title(:reactivation_nudge, _), do: "We've missed you on huddlz"

  # huddlz staff
  defp title(:words_held, _), do: "Someone's words were held"

  defp title(:account_reported, %{"paused_by" => count, "reason" => reason}),
    do: "Chat paused after #{count} people reported: #{reason}"

  defp title(:account_reported, %{"reason" => reason}), do: "An account was reported: #{reason}"

  # Fallback to the registry label for any trigger missing a clause above
  defp title(trigger, _) do
    case Triggers.fetch(trigger) do
      {:ok, %{label: label}} -> label
      :error -> "Notification"
    end
  end

  # ─── Descriptions ──────────────────────────────────────────────────────
  # Use absolute dates rather than relative phrasing. Leave nil when a
  # description would just restate the title.

  defp description(trigger, %{"starts_at_iso" => _iso} = payload)
       when trigger in [:rsvp_confirmation, :huddl_new] or is_tuple(trigger),
       do: maybe_absolute_date("Starts ", payload)

  defp description(:huddl_updated, payload),
    do: changed_description(payload, "Scheduled for ")

  defp description(:huddl_series_updated, payload),
    do: changed_description(payload, "Next huddl: ")

  defp description(:huddl_cancelled, %{"cancellation_reason" => reason})
       when is_binary(reason) and reason != "",
       do: reason

  defp description(:group_member_removed, _),
    do: "You've lost access to its members-only huddlz, and any RSVPs you had to upcoming ones."

  defp description(:spot_released, %{"group_name" => group} = payload) do
    members_only = "Only members of #{group} can go now."

    if payload["starts_at_iso"],
      do: "#{members_only} Scheduled for #{formatted_start(payload)}.",
      else: members_only
  end

  # The words are filled in as the notification is read or pushed, never stored.
  defp description(:organizer_update, %{"update_body" => body}), do: body

  defp description(:message_reported, %{"reason" => reason}),
    do: "What's wrong: #{reason}. Remove it if it doesn't belong there."

  defp description(:words_held, %{"held_as" => held_as}) when is_binary(held_as),
    do: "They read as #{held_as}, and weren't sent."

  defp description(:words_held, _), do: "They weren't sent."

  defp description(:account_reported, %{"paused_by" => _count}),
    do: "Their messages are hidden until you decide."

  defp description(:group_join_suggestion, %{"huddl_title" => huddl}),
    do: "You RSVPd to #{huddl} and are not a member yet."

  defp description(:sticker_earned, %{"stickers" => [_, _ | _] = names}) do
    case Enum.split(names, 3) do
      {first, []} -> Enum.join(first, ", ")
      {first, rest} -> "#{Enum.join(first, ", ")} and #{length(rest)} more"
    end
  end

  defp description(_, _), do: nil

  defp maybe_absolute_date(prefix, payload) do
    case DateTimeFormatter.format_date_iso(
           payload["starts_at_iso"],
           DateTimeFormatter.time_zone_from_payload(payload)
         ) do
      nil -> nil
      date -> prefix <> Enum.join([date | List.wrap(DateTimeFormatter.every(payload))], ", then ")
    end
  end

  defp changed_description(payload, schedule_prefix) do
    changed = "Changed: #{ChangedFields.summary(payload)}."

    if schedule_changed?(payload) do
      changed <> " " <> schedule_prefix <> formatted_start(payload) <> "."
    else
      changed
    end
  end

  defp schedule_changed?(%{"changed_fields" => fields}) when is_list(fields),
    do: Enum.any?(fields, &(&1 in @schedule_fields))

  defp schedule_changed?(_payload), do: false

  defp formatted_start(payload) do
    DateTimeFormatter.format_starts_at_iso(
      payload["starts_at_iso"],
      DateTimeFormatter.time_zone_from_payload(payload),
      "the scheduled time"
    )
  end

  # ─── Source URLs ───────────────────────────────────────────────────────

  defp source_url(_trigger, %{"target_path" => "/notifications"}), do: "/notifications"

  defp source_url(trigger, %{"report_id" => id}) when trigger in [:words_held, :account_reported],
    do: "/admin/reports?review=#{id}#report-#{id}"

  # The suggestion is about the group; the huddl is only why it was raised.
  defp source_url(:social_connection_stopped, %{"group_slug" => slug}) when is_binary(slug),
    do: "/organize/#{slug}/social"

  defp source_url(:group_join_suggestion, %{"group_slug" => slug}) when is_binary(slug),
    do: "/groups/#{slug}"

  defp source_url(:chat_messages, %{"group_slug" => slug, "huddl_id" => huddl_id}),
    do: "/groups/#{slug}/huddlz/#{huddl_id}#huddl-chat"

  defp source_url(:message_reported, %{"message_id" => id} = payload),
    do: "/groups/#{payload["group_slug"]}/huddlz/#{payload["huddl_id"]}#message-#{id}"

  defp source_url(_trigger, %{"group_slug" => slug, "huddl_id" => huddl_id})
       when is_binary(slug) and is_binary(huddl_id),
       do: "/groups/#{slug}/huddlz/#{huddl_id}"

  defp source_url(_trigger, %{"group_slug" => slug}) when is_binary(slug),
    do: "/groups/#{slug}"

  defp source_url(:group_invitation, %{"invitation_id" => id}) when is_binary(id),
    do: "/invitations/#{id}"

  defp source_url(:sticker_earned, _), do: "/stickers"
  defp source_url(:password_changed, _), do: "/profile"
  defp source_url(:account_role_changed, _), do: "/profile"
  defp source_url(_trigger, _payload), do: nil
end
