defmodule Huddlz.Notifications.HuddlAccess do
  @moduledoc """
  What a notification's recipient may see of the huddl it is about.

  Holding an RSVP or waitlist row says who signed up, not who can still open
  the huddl: a membership ends, a role changes, a huddl becomes members-only.
  Single deliveries use the authorized page reads. Fan-out checks the same
  huddl and group visibility for all recipients in a single query.
  Queued payloads are never trusted as a source of meeting links.

  A payload that carries anything about a huddl says which one: any
  `"huddl_…"` key, or `"calendar_huddlz"`, comes with `"huddl_id"`. That id is
  what the check reads, so details without it could never be checked.

  Two notifications reach someone who cannot open the huddl, because they had
  a spot and might turn up. `:spot_released` tells them the huddl closed to
  them, under the title they last could read and without a huddl's keys
  (`Huddlz.Notifications.Payload.closed_huddl/2`). `:huddl_cancelled` is
  checked when it is raised, and is sent whatever has closed since.
  """

  import Ecto.Query, only: [from: 2, dynamic: 1, dynamic: 2]
  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Repo

  @doc """
  Whether `user` can open the page of every huddl the payload names: its own
  `"huddl_id"` and each calendar entry of a series summary. A payload naming
  no huddl is not about one, so there is nothing to check. One that carries a
  huddl's details without its id cannot be checked, and is never readable.

  Raises when the lookup itself fails, so a queued delivery is retried rather
  than counted as skipped.
  """
  @spec readable?(map(), User.t()) :: boolean()
  def readable?(payload, %User{} = user) do
    ids = named_huddl_ids(payload)
    identified?(payload) and MapSet.subset?(MapSet.new(ids), readable_ids(ids, user))
  end

  @doc """
  The subset of `ids` whose page `user` can open. The page needs the huddl and
  the group that hosts it, each read as that person: a cancelled huddl stays
  readable through RSVP history after its group has closed to them, and its
  page does not.
  """
  @spec readable_ids([Ecto.UUID.t()], User.t()) :: MapSet.t(Ecto.UUID.t())
  def readable_ids([], _user), do: MapSet.new()

  def readable_ids(ids, %User{} = user) do
    Huddl
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :group_id])
    |> Ash.Query.load(:group)
    |> Ash.read!(actor: user)
    |> Enum.filter(&match?(%Huddl{group: %Group{}}, &1))
    |> MapSet.new(& &1.id)
  end

  @doc "Keeps recipients who can open every huddl in their stored payload."
  def readable_deliveries(deliveries) do
    required = Enum.map(deliveries, fn {_, payload} -> named_huddl_ids(payload) end)
    user_ids = Enum.map(deliveries, &elem(&1, 0))
    readable = readable_pairs(user_ids, required |> List.flatten() |> Enum.uniq())

    for {{user_id, _payload} = delivery, ids} <- Enum.zip(deliveries, required),
        Enum.all?(ids, &MapSet.member?(readable, {user_id, &1})),
        do: delivery
  end

  @doc """
  Reads the visible {person, huddl} pairs for a fan-out in one query.
  The group must admit the person as well as the huddl. The parity test
  compares this join with the two authorized resource reads across lifecycle
  states, group visibility, roster roles and RSVP history.
  """
  def readable_pairs([], _huddl_ids), do: MapSet.new()
  def readable_pairs(_user_ids, []), do: MapSet.new()

  def readable_pairs(user_ids, huddl_ids) do
    published = published_access()
    organizer = organizer_access()
    cancelled = cancelled_access()
    huddl_visible = dynamic(^published or ^organizer or ^cancelled)

    from(h in Huddl,
      as: :huddl,
      join: g in Group,
      as: :group,
      on: g.id == h.group_id,
      cross_join: u in User,
      as: :person,
      left_join: m in GroupMember,
      as: :membership,
      on: m.group_id == g.id and m.user_id == u.id,
      left_join: a in HuddlAttendee,
      as: :attendance,
      on: a.huddl_id == h.id and a.user_id == u.id,
      where: h.id in ^huddl_ids and u.id in ^user_ids,
      # Group.read_with_archived admits active public groups and current members.
      where: (g.is_public and is_nil(g.archived_at)) or not is_nil(m.id),
      where: ^huddl_visible,
      select: {u.id, h.id}
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp published_access do
    dynamic(
      [huddl: h, group: g, membership: m],
      not is_nil(h.published_at) and
        ((not h.is_private and g.is_public and is_nil(g.archived_at)) or
           (is_nil(h.cancelled_at) and not is_nil(m.id)))
    )
  end

  defp organizer_access do
    dynamic(
      [huddl: h, group: g, person: u, membership: m],
      (is_nil(h.published_at) or not is_nil(h.cancelled_at)) and
        (g.owner_id == u.id or m.role == :organizer)
    )
  end

  defp cancelled_access do
    dynamic(
      [huddl: h, group: g, attendance: a],
      not is_nil(h.cancelled_at) and
        (not is_nil(a.id) or
           (not h.is_private and g.is_public and not is_nil(g.archived_at)))
    )
  end

  @doc """
  Raises unless a payload carrying a huddl's details also carries its id.
  Checked when a notification is raised, so a trigger that would slip past
  the access check fails in its first test instead.
  """
  @spec require_huddl_id!(map(), atom()) :: :ok
  def require_huddl_id!(payload, trigger) do
    if identified?(payload) do
      :ok
    else
      raise ArgumentError,
            "the #{inspect(trigger)} payload carries a huddl's details " <>
              "(#{payload |> huddl_detail_keys() |> Enum.join(", ")}) without \"huddl_id\", " <>
              "so who can see that huddl cannot be checked. Add \"huddl_id\" to the payload."
    end
  end

  defp identified?(payload) do
    huddl_detail_keys(payload) == [] or
      (is_binary(payload["huddl_id"]) and calendar_identified?(payload))
  end

  # Each date a series summary lists is a huddl of its own.
  defp calendar_identified?(payload) do
    payload["calendar_huddlz"]
    |> List.wrap()
    |> Enum.all?(&match?(%{"huddl_id" => id} when is_binary(id), &1))
  end

  # Atom keys count too: the stored payload has string keys either way, and
  # the id is only ever read under its string key.
  defp huddl_detail_keys(payload) do
    for key <- Map.keys(payload),
        is_binary(key) or is_atom(key),
        name = to_string(key),
        name == "calendar_huddlz" or String.starts_with?(name, "huddl_"),
        do: name
  end

  @doc """
  The huddl as its recipient sees it, for the emails that are rebuilt from the
  current row. Read as the recipient: a read with no actor finds only huddlz
  anyone can open, so it would never find a members-only one. Raises when the
  recipient cannot open the huddl.
  """
  def for_recipient!(id, user) do
    huddl =
      id
      |> Communities.get_huddl!(actor: user, load: :visible_virtual_link)
      |> Ash.load!(:group, authorize?: false)

    %{huddl | virtual_link: huddl.visible_virtual_link}
  end

  def virtual_link(id, user) when is_binary(id) do
    case Communities.get_huddl(id, actor: user, load: :visible_virtual_link) do
      {:ok, huddl} -> huddl.visible_virtual_link
      {:error, _} -> nil
    end
  end

  def virtual_link(_id, _user), do: nil

  @doc "Whether the person has an RSVP, not just a waitlist spot, on a huddl that is still on."
  @spec going?(Ecto.UUID.t(), User.t()) :: boolean()
  def going?(huddl_id, user) do
    not is_nil(
      Communities.get_huddl_still_on!(huddl_id, %{attendee_id: user.id}, authorize?: false)
    )
  end

  defp named_huddl_ids(payload) do
    calendar_ids = for %{"huddl_id" => id} <- List.wrap(payload["calendar_huddlz"]), do: id

    [payload["huddl_id"] | calendar_ids]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end
end
