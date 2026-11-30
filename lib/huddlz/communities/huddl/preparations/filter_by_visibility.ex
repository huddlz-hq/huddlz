defmodule Huddlz.Communities.Huddl.Preparations.FilterByVisibility do
  @moduledoc """
  Filters huddlz based on visibility and lifecycle rules:
  - Published and cancelled public huddlz in public groups are visible to everyone, before and after they end
  - Published private huddlz are only visible to group members
  - Drafts are visible only to the group's current owner and organizers
  - Private cancelled huddlz remain visible to the group's current owner and
    organizers, and to people with RSVP history
  - Having created a huddl grants nothing: access follows the current role

  This preparation leverages Ash calculations and relationships for a more
  declarative approach to visibility filtering.
  """
  use Ash.Resource.Preparation
  require Ash.Query

  def prepare(query, _opts, %{actor: nil}) do
    query
    |> Ash.Query.load([:group, :is_publicly_visible])
    |> Ash.Query.filter(is_publicly_visible)
  end

  # One declarative database predicate is safer here than merging separately
  # fetched lifecycle result sets, and keeps every visibility branch in SQL.
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def prepare(query, _opts, %{actor: actor}) do
    query
    |> Ash.Query.load([:group, :is_publicly_visible])
    |> Ash.Query.filter(is_nil(group.archived_at) or exists(group.members, id == ^actor.id))
    |> Ash.Query.filter(
      (cancelled and
         (is_publicly_visible == true or
            (is_private == false and group.is_public == true and
               not is_nil(group.archived_at) and exists(group.members, id == ^actor.id)))) or
        (published and not cancelled and
           (is_publicly_visible == true or exists(group.members, id == ^actor.id))) or
        ((cancelled or not published) and
           (group.owner_id == ^actor.id or
              exists(
                group.group_members,
                user_id == ^actor.id and role == :organizer
              ))) or
        (cancelled and exists(attendees, user_id == ^actor.id))
    )
  end
end
