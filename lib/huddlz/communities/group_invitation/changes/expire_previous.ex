defmodule Huddlz.Communities.GroupInvitation.Changes.ExpirePrevious do
  @moduledoc false

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      group_id = Ash.Changeset.get_argument(changeset, :group_id)
      invitee_ids = List.wrap(Ash.Changeset.get_attribute(changeset, :invitee_id))

      email = Ash.Changeset.get_attribute(changeset, :email)

      GroupInvitation
      |> Ash.Query.filter(
        group_id == ^group_id and (email == ^email or invitee_id in ^invitee_ids) and
          status == :pending and
          expires_at <= now()
      )
      |> Ash.read!(authorize?: false)
      |> Enum.each(&Communities.expire_group_invitation!(&1, Huddlz.Audit.nested_opts(changeset)))

      changeset
    end)
  end
end
