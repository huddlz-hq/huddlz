defmodule LiveInboxSteps do
  @moduledoc "What reaches someone, or is settled, while they have their notifications open."
  use Cucumber.StepDefinition

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Notifications

  require Ash.Query

  step "{string} marks everything as read in another session", %{args: [email]} = context do
    :ok = Notifications.mark_all_read(find_user(email))
    context
  end

  step "the owner invites {string} to {string}", %{args: [email, group_name]} = context do
    group = find_group(group_name)
    Communities.invite_to_group!(group.id, find_user(email).id, :member, actor: group.owner)
    context
  end

  step "the owner revokes the invitation of {string} to {string}",
       %{args: [email, group_name]} = context do
    email
    |> find_invitation(group_name)
    |> Communities.revoke_group_invitation!(actor: find_group(group_name).owner)

    context
  end

  step "{string} declines the invitation to {string}", %{args: [email, group_name]} = context do
    email
    |> find_invitation(group_name)
    |> Communities.decline_group_invitation!(actor: find_user(email))

    context
  end

  defp find_invitation(email, group_name) do
    group = find_group(group_name)

    [actor: find_user(email)]
    |> Communities.group_invitations_for_actor!()
    |> Enum.find(&(&1.group_id == group.id))
  end

  defp find_group(name) do
    Group
    |> Ash.Query.filter(name == ^name)
    |> Ash.Query.load(:owner)
    |> Ash.read_one!(authorize?: false)
  end

  defp find_user(email), do: Accounts.get_by_email!(email, authorize?: false)
end
