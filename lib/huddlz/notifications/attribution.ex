defmodule Huddlz.Notifications.Attribution do
  @moduledoc """
  Resolves the people named in notification payloads at delivery and read time.
  A stored name is a snapshot, not permission to expose a suspended account.
  Older payloads without a person ID use "Someone": names are not identities.

  Who is going to a huddl is shown only to people with an RSVP or a waitlist
  spot on it, organizers included (ADR-0008). News of an RSVP therefore names
  the person only while its reader has one.
  """

  alias Huddlz.Accounts.User
  alias Huddlz.Accounts.User.Changes.DeleteAccount
  alias Huddlz.Accounts.User.Preparations.NeutralizeSuspended
  alias Huddlz.Communities

  require Ash.Query

  @people [
    {"rsvper_id", "rsvper_display_name"},
    {"joiner_id", "joiner_display_name"},
    {"inviter_id", "inviter_name"},
    {"previous_owner_id", "previous_owner_display_name"},
    {"new_owner_id", "new_owner_display_name"}
  ]

  @rsvper ["rsvper_id", "rsvper_display_name"]

  @spec resolve(map(), User.t()) :: map()
  def resolve(payload, reader), do: resolve_many([payload], reader) |> hd()

  @spec resolve_many([map()], User.t()) :: [map()]
  def resolve_many(payloads, reader) do
    payloads = withhold_rsvpers(payloads, reader)

    ids =
      for payload <- payloads,
          {id_key, _name_key} <- @people,
          id = payload[id_key],
          not is_nil(id),
          uniq: true,
          do: id

    people = account_statuses(ids)
    Enum.map(payloads, &resolve_people(&1, people))
  end

  defp withhold_rsvpers(payloads, reader) do
    spots = payloads |> Enum.filter(&names_rsvper?/1) |> spots(reader)

    Enum.map(payloads, fn payload ->
      if payload["huddl_id"] in spots, do: payload, else: Map.drop(payload, @rsvper)
    end)
  end

  defp names_rsvper?(payload), do: Enum.any?(@rsvper, &is_map_key(payload, &1))

  defp spots(payloads, reader) do
    case for %{"huddl_id" => id} <- payloads, uniq: true, do: id do
      [] ->
        []

      huddl_ids ->
        huddl_ids
        |> Communities.list_huddl_notification_recipients!(
          query: [filter: [user_id: reader.id]],
          authorize?: false
        )
        |> Enum.map(& &1.huddl_id)
    end
  end

  defp account_statuses([]), do: %{}

  defp account_statuses(ids) do
    User
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :suspended_at, :deleted_at])
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, account_status(&1)})
  end

  defp account_status(%User{deleted_at: deleted_at}) when not is_nil(deleted_at), do: :deleted

  defp account_status(%User{} = user),
    do: if(User.suspended?(user), do: :suspended, else: :active)

  defp resolve_people(payload, people) do
    Enum.reduce(@people, payload, fn {id_key, name_key}, payload ->
      if Map.has_key?(payload, name_key) do
        name = display_name(payload[name_key], Map.fetch(people, payload[id_key]))
        Map.put(payload, name_key, name)
      else
        payload
      end
    end)
  end

  defp display_name(_name, {:ok, :deleted}), do: DeleteAccount.display_name()
  defp display_name(_name, {:ok, :suspended}), do: NeutralizeSuspended.label()
  defp display_name(name, {:ok, :active}), do: name
  defp display_name(_name, :error), do: "Someone"
end
