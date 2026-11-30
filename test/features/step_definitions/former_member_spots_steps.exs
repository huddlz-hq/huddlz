defmodule FormerMemberSpotsSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions

  require Ash.Query

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.{Huddl, HuddlAttendee}
  alias Huddlz.Notifications

  step "the owner cancels {string}", %{args: [title]} = context do
    huddl = find_huddl(title)
    Communities.cancel_huddl!(huddl, "The venue is closed", actor: huddl.group.owner)
    context
  end

  step "{string} is told that {string} was cancelled", %{args: [email, title]} = context do
    assert [_notice] = cancellation_notices(email, title)
    context
  end

  step "{string} is not told that {string} was cancelled", %{args: [email, title]} = context do
    assert [] = cancellation_notices(email, title)
    context
  end

  step "{string} still has their RSVP to {string}", %{args: [email, title]} = context do
    user = Accounts.get_by_email!(email, authorize?: false)

    assert HuddlAttendee
           |> Ash.Query.filter(user_id == ^user.id and huddl_id == ^find_huddl(title).id)
           |> Ash.exists?(authorize?: false)

    context
  end

  defp cancellation_notices(email, title) do
    user = Accounts.get_by_email!(email, authorize?: false)

    [actor: user, page: false]
    |> Notifications.list_for_user!()
    |> Enum.filter(&(&1.trigger == "huddl_cancelled" and &1.payload["huddl_title"] == title))
  end

  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.Query.load(group: :owner)
    |> Ash.read_one!(authorize?: false)
  end
end
