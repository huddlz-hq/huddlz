defmodule Huddlz.Notifications.HuddlAccess do
  @moduledoc """
  What a notification's recipient may see of the huddl it is about.

  Holding an RSVP or waitlist row says who signed up, not who can still open
  the huddl: a membership ends, a role changes, a huddl becomes members-only.
  Everything here reads the huddl as the recipient, the way the huddl page
  does, so a notification never says more than the page would.
  Queued payloads are never trusted as a source of meeting links.

  A payload that carries anything about a huddl says which one: any
  `"huddl_…"` key, or `"calendar_huddlz"`, comes with `"huddl_id"`. That id is
  what the check reads, so details without it could never be checked.
  """

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.Huddl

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

  defp named_huddl_ids(payload) do
    calendar_ids = for %{"huddl_id" => id} <- List.wrap(payload["calendar_huddlz"]), do: id

    [payload["huddl_id"] | calendar_ids]
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end
end
