defmodule Huddlz.Accounts.AccountBehind do
  @moduledoc """
  Who owns a group, or organized a huddl, that the actor can see. Apps that
  never learn a person's identity, like the iOS app, report and block "the
  owner of this group" or "the organizer of this huddl", and this lookup
  turns that into the account behind it without putting the account in any
  response.
  """

  alias Huddlz.Communities.{Group, Huddl}

  @doc "The account's id, or `:error` when the actor cannot see the group or huddl."
  def fetch(Group, id, actor), do: fetch(Group, id, :owner_id, actor)
  def fetch(Huddl, id, actor), do: fetch(Huddl, id, :creator_id, actor)

  defp fetch(resource, id, key, actor) when is_binary(id) do
    case Ash.get(resource, id, actor: actor) do
      {:ok, record} -> Map.fetch(record, key)
      _ -> :error
    end
  end

  defp fetch(_resource, _id, _key, _actor), do: :error
end
