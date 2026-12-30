defmodule Huddlz.Communities.Changes.LimitInvitations do
  @moduledoc """
  Caps how many people one person can invite or add to groups in a day. Each one
  gets an email they didn't ask for.

  An invitation that's refused or fails costs nothing. One that succeeds counts, even
  if a transaction the caller opened around it is undone later; nothing here does that.
  Several at the very same moment can go a little past the limit.
  """
  use Ash.Resource.Change

  alias Huddlz.RateLimit

  @day :timer.hours(24)
  @per_day 30
  @invited_by [:email, :invitee_id, :user_id]

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&refuse_one_too_many/1)
    |> Ash.Changeset.after_transaction(&count/2)
  end

  defp refuse_one_too_many(changeset) do
    key = key(changeset)

    if key && RateLimit.reached?(key, @day, @per_day) do
      Ash.Changeset.add_error(changeset,
        field: Enum.find(@invited_by, &Ash.Changeset.get_argument(changeset, &1)),
        message: "You can invite or add #{@per_day} people a day. Try again tomorrow."
      )
    else
      changeset
    end
  end

  defp count(changeset, {:ok, _saved} = result) do
    if key = key(changeset), do: RateLimit.hit(key, @day, @per_day)
    result
  end

  defp count(_changeset, result), do: result

  # Counts for whoever runs the action, who may not be known before that. What huddlz
  # does by itself counts for nobody.
  defp key(%{context: %{private: %{actor: %{id: id}}}}), do: "invitations:#{id}"
  defp key(_changeset), do: nil
end
