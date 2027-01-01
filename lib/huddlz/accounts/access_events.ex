defmodule Huddlz.Accounts.AccessEvents do
  @moduledoc """
  Tells the pages a person has open that what they may do has changed, so
  each page decides again instead of carrying on with the access it loaded.

  A page authorizes when it mounts and then keeps the account it loaded for
  as long as it stays open. A new password, a new account role, a new role in
  a group or the end of a membership all leave that copy behind, so each one
  is announced here once it has committed.

  The process that made the change is skipped: the page a person changes
  their own password or leaves a group from already answers for itself.
  """

  @pubsub Huddlz.PubSub

  @behaviour Ash.Notifier

  @impl true
  def requires_original_data?(_resource, _action), do: false

  # Mirrors `log_out_everywhere`: any update that writes a new password hash
  # has just revoked the account's sessions.
  @impl true
  def notify(%Ash.Notifier.Notification{
        action: %{type: :update},
        changeset: %Ash.Changeset{} = changeset,
        data: %{id: user_id}
      }) do
    if Enum.any?([:role, :hashed_password], &Ash.Changeset.changing_attribute?(changeset, &1)) do
      changed(user_id)
    end

    :ok
  end

  def notify(_notification), do: :ok

  def changed(user_id) when is_binary(user_id) do
    Phoenix.PubSub.broadcast_from(@pubsub, self(), topic(user_id), {:access_changed, user_id})
  end

  @doc "What the person may do changed in one group, and nowhere else."
  def changed(user_id, group_id) when is_binary(user_id) and is_binary(group_id) do
    Phoenix.PubSub.broadcast_from(
      @pubsub,
      self(),
      topic(user_id),
      {{:access_changed, group_id}, user_id}
    )
  end

  def subscribe(user_id) when is_binary(user_id) do
    Phoenix.PubSub.subscribe(@pubsub, topic(user_id))
  end

  defp topic(user_id), do: "user_access:#{user_id}"
end
