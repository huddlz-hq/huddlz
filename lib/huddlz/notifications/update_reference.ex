defmodule Huddlz.Notifications.UpdateReference do
  @moduledoc """
  Fills in what an organizer's update says as its notification is read or sent.

  A notification only names its update. The words are read as the recipient, so an
  update that was removed, or a spot that was given up, is `:unavailable`. The huddl's
  title and address are read too, since a group can move.
  """

  alias Huddlz.Communities.HuddlUpdate
  alias Huddlz.Notifications.Payload

  require Ash.Query

  def resolve_many(messages, user) do
    ids = for {:organizer_update, %{"update_id" => id}} <- messages, uniq: true, do: id
    updates = updates(ids, user)

    Enum.map(messages, fn
      {:organizer_update, payload} -> resolve(payload, updates[payload["update_id"]])
      message -> message
    end)
  end

  defp updates([], _user), do: %{}

  defp updates(ids, user) do
    HuddlUpdate
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load([:author_name, huddl: [:group]])
    |> Ash.read!(actor: user)
    |> Map.new(&{&1.id, &1})
  end

  defp resolve(_payload, nil), do: :unavailable

  defp resolve(payload, update) do
    {:organizer_update,
     payload
     |> Map.merge(huddl(update.huddl))
     |> Map.merge(%{"update_body" => update.body, "author_name" => update.author_name})}
  end

  # What the person can't see any more stays as the notification has it.
  defp huddl(%{group: %{}} = huddl), do: Payload.huddl(huddl)
  defp huddl(_huddl), do: %{}
end
