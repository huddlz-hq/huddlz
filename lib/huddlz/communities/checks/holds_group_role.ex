defmodule Huddlz.Communities.Checks.HoldsGroupRole do
  @moduledoc """
  Whether the actor holds a role in the group an action names, rather than the
  group of the record it runs on: a new record has none yet, and an image is
  assigned to a group or huddl given as an argument.

    * `:role` — `:owner` or `:organizer` (the owner too) of an active group,
      or `:member`, anyone with a place in the group, archived or not.
      `:organizer_even_if_archived` goes by the membership alone, so it
      still holds once the group is archived.
    * `:via` — the argument or attribute naming the group: `:group_id`, or
      `:huddl_id` for the group of a huddl the actor can read.
  """
  use Ash.Policy.SimpleCheck

  alias Ash.{Changeset, Query}
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, GroupRoles}

  @impl true
  def describe(opts), do: "actor is #{opts[:role]} of the group named by #{opts[:via]}"

  @impl true
  def match?(%{id: _} = actor, %{subject: subject}, opts) do
    case group_id(opts[:via], named(subject, opts[:via]), actor) do
      nil -> false
      group_id -> holds?(opts[:role], actor, group_id)
    end
  end

  def match?(_actor, _context, _opts), do: false

  defp named(%Changeset{} = changeset, field),
    do: Changeset.get_argument(changeset, field) || Changeset.get_attribute(changeset, field)

  defp named(%Query{} = query, field), do: Query.get_argument(query, field)

  defp group_id(_via, nil, _actor), do: nil
  defp group_id(:group_id, group_id, _actor), do: group_id

  defp group_id(:huddl_id, huddl_id, actor) do
    case Communities.get_huddl(huddl_id, actor: actor) do
      {:ok, %{group_id: group_id}} -> group_id
      _ -> nil
    end
  end

  defp holds?(:owner, %{id: actor_id}, group_id),
    do: match?({:ok, %{owner_id: ^actor_id}}, Ash.get(Group, group_id, authorize?: false))

  defp holds?(:organizer, actor, group_id), do: GroupRoles.owns_or_organizes?(actor, group_id)

  defp holds?(:organizer_even_if_archived, actor, group_id),
    do: GroupRoles.has_membership_role?(actor, group_id, [:owner, :organizer])

  defp holds?(:member, actor, group_id) do
    holds?(:owner, actor, group_id) or
      GroupRoles.has_membership_role?(actor, group_id, [:owner, :organizer, :member])
  end
end
