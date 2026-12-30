defmodule Huddlz.Communities.Huddl.Changes.SendReminder do
  @moduledoc """
  Stamps the relevant `reminder_*_sent_at` column and fans out
  `:huddl_reminder_24h` or `:huddl_reminder_1h` notifications to
  everyone going to the huddl. The waitlist is left out: a reminder says the
  person is going.

  Invoked by the AshOban-scheduled `:send_24h_reminder` and
  `:send_1h_reminder` update actions on `Huddl`. Recipients are
  resolved at fire time so users who RSVP after the huddl was
  created still receive the reminder.

  Required option: `kind: :h24 | :h1`.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, opts, _context) do
    kind = Keyword.fetch!(opts, :kind)
    stamp_attr = stamp_attribute(kind)
    trigger = trigger_atom(kind)

    changeset
    |> Ash.Changeset.force_change_attribute(stamp_attr, DateTime.utc_now())
    |> Ash.Changeset.after_action(fn _cs, huddl -> fan_out(huddl, trigger) end)
  end

  defp fan_out(huddl, trigger) do
    huddl = Ash.load!(huddl, [:group], authorize?: false)
    user_ids = RecipientHelpers.going_user_ids(huddl.id)

    Notifications.deliver_many(user_ids, trigger, Payload.huddl(huddl, [:starts_at, :time_zone]))

    {:ok, huddl}
  end

  defp stamp_attribute(:h24), do: :reminder_24h_sent_at
  defp stamp_attribute(:h1), do: :reminder_1h_sent_at

  defp trigger_atom(:h24), do: :huddl_reminder_24h
  defp trigger_atom(:h1), do: :huddl_reminder_1h
end
