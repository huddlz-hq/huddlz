defmodule Huddlz.Communities.Changes.LimitInvitations do
  @moduledoc """
  Caps how many people one person can invite or add to groups in a day. Each one
  gets an email they didn't ask for.
  """
  use Ash.Resource.Change

  @per_day 30
  @invited_by [:email, :invitee_id, :user_id]

  @impl true
  def change(changeset, _opts, %{actor: nil}), do: changeset

  def change(changeset, _opts, %{actor: actor}),
    do: Ash.Changeset.before_action(changeset, &count(&1, actor))

  defp count(changeset, actor) do
    case Huddlz.RateLimit.hit("invitations:#{actor.id}", :timer.hours(24), @per_day) do
      {:allow, _count} ->
        changeset

      {:deny, _retry_after} ->
        Ash.Changeset.add_error(changeset,
          field: Enum.find(@invited_by, &Ash.Changeset.get_argument(changeset, &1)),
          message: "You can invite or add #{@per_day} people a day. Try again tomorrow."
        )
    end
  end
end
