defmodule Huddlz.Communities.Huddl.Changes.NotifyMeaningfulUpdate do
  @moduledoc """
  Enqueues notifications when a huddl is edited in a way that affects an
  attendee's plans — i.e. one of `:title`, `:starts_at`, `:ends_at`,
  `:physical_location`, `:time_zone`, `:virtual_link`, `:max_attendees`, or `:is_private` is
  in the changeset. Cosmetic edits (description, thumbnail, etc.) do not
  trigger a notification, and neither does a new attendee limit alone: it takes
  nobody's spot, and whoever gets one from the waitlist hears that instead.

  Emails everyone who has RSVP'd to the huddl (except the person making the edit)
  to tell them it changed. Whole-series edits are handled by
  `EditRecurringHuddlz`, which sends one C4 summary per affected person instead
  of allowing this C2 notifier to fan out once per occurrence.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @attendee_affecting_attrs [
    :title,
    :starts_at,
    :ends_at,
    :physical_location,
    :time_zone,
    :virtual_link,
    :max_attendees,
    :is_private
  ]

  @impl true
  def change(changeset, _opts, _context) do
    changed_fields = changed_fields(changeset)

    if series_edit?(changeset) or changed_fields == [] do
      changeset
    else
      Ash.Changeset.after_action(changeset, &notify_one(&1, &2, changed_fields))
    end
  end

  @doc false
  @spec changed_fields(Ash.Changeset.t()) :: [atom()]
  def changed_fields(changeset) do
    Enum.filter(@attendee_affecting_attrs, fn attribute ->
      Ash.Changeset.changing_attribute?(changeset, attribute)
    end)
  end

  @doc false
  @spec payload(struct(), struct(), [atom()]) :: map()
  def payload(huddl, group, changed_fields) do
    %{huddl | group: group}
    |> Payload.huddl([:starts_at, :ends_at, :time_zone, :description, :physical_location])
    |> Map.put("changed_fields", Enum.map(changed_fields, &to_string/1))
    |> use_accessible_target(huddl)
  end

  defp series_edit?(changeset), do: Ash.Changeset.get_argument(changeset, :edit_type) == "all"

  defp suppressed?(changeset) do
    Ash.Changeset.get_argument(changeset, :suppress_update_notification) == true
  end

  @doc false
  def notify_one(cs, huddl, fields) do
    unless fields in [[], [:max_attendees]] or suppressed?(cs) do
      loaded = Ash.load!(huddl, :group, authorize?: false)

      recipients =
        RecipientHelpers.rsvp_user_ids(huddl.id, exclude: RecipientHelpers.actor_id(cs))

      Notifications.deliver_many(
        recipients,
        :huddl_updated,
        payload(loaded, loaded.group, fields)
      )
    end

    {:ok, huddl}
  end

  defp use_accessible_target(payload, %{is_private: true}),
    do: Map.put(payload, "target_path", "/notifications")

  defp use_accessible_target(payload, _huddl), do: payload
end
