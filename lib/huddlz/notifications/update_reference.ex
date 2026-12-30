defmodule Huddlz.Notifications.UpdateReference do
  @moduledoc """
  Fills in what an organizer's update says as its notification is read or sent.

  A notification only names its update. The words are read as the recipient, so an
  update that was removed, or that they may not read any more, is `:unavailable`.
  """

  alias Huddlz.Communities.HuddlUpdate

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
    |> Ash.Query.load(:author_name)
    |> Ash.read!(actor: user)
    |> Map.new(&{&1.id, &1})
  end

  defp resolve(_payload, nil), do: :unavailable

  defp resolve(payload, update) do
    {:organizer_update,
     Map.merge(payload, %{"update_body" => update.body, "author_name" => update.author_name})}
  end
end
