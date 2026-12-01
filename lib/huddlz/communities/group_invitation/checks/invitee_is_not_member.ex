defmodule Huddlz.Communities.GroupInvitation.Checks.InviteeIsNotMember do
  @moduledoc false

  use Ash.Resource.Validation

  require Ash.Query

  alias Huddlz.Communities.GroupMember

  @impl true
  def init(opts), do: {:ok, opts}

  @impl true
  def validate(changeset, _opts, _context) do
    group_id = Ash.Changeset.get_argument(changeset, :group_id)
    invitee_ids = List.wrap(Ash.Changeset.get_attribute(changeset, :invitee_id))
    email = Ash.Changeset.get_attribute(changeset, :email)

    # An account that has not confirmed the invited address is not bound to
    # the invitation, but it can already be a member.
    GroupMember
    |> Ash.Query.filter(
      group_id == ^group_id and (user_id in ^invitee_ids or user.email == ^email)
    )
    |> Ash.exists?(authorize?: false)
    |> case do
      true -> {:error, field: :invitee_id, message: "is already a member of this group"}
      false -> :ok
    end
  end
end
