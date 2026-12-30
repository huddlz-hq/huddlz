defmodule Huddlz.Communities.Changes.LimitInvitations do
  @moduledoc """
  Caps how many people one person can invite or add to groups in a day. Each one
  gets an email they didn't ask for.

  It counts what was saved, so an invitation that's refused costs nothing. One too
  many is undone before anybody hears of it: list this before the changes that tell
  people.
  """
  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidArgument

  @per_day 30
  @invited_by [:email, :invitee_id, :user_id]

  @impl true
  def change(changeset, _opts, _context), do: Ash.Changeset.after_action(changeset, &count/2)

  defp count(%{context: %{private: %{actor: %{id: id}}}} = changeset, saved) do
    case Huddlz.RateLimit.hit("invitations:#{id}", :timer.hours(24), @per_day) do
      {:allow, _count} -> {:ok, saved}
      {:deny, _retry_after} -> {:error, one_too_many(changeset)}
    end
  end

  defp count(_changeset, saved), do: {:ok, saved}

  defp one_too_many(changeset) do
    InvalidArgument.exception(
      field: Enum.find(@invited_by, &Ash.Changeset.get_argument(changeset, &1)),
      message: "You can invite or add #{@per_day} people a day. Try again tomorrow."
    )
  end
end
