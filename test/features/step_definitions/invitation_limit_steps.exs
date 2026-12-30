defmodule InvitationLimitSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import HuddlzWeb.ApiCase, only: [authenticated_conn: 2, gql_post: 3]
  import Swoosh.TestAssertions, only: [refute_email_sent: 1]

  alias Huddlz.Communities

  step "invitations are limited per day", _context do
    Huddlz.RateLimitTestHelper.enable_rate_limiting()
  end

  step "{string} has one invitation left today for {string}",
       %{args: [email, group_name]} = context do
    owner = find_user(context, email)
    group = find_group(context, group_name)

    for number <- 1..29 do
      Communities.invite_to_group_by_email!(
        group.id,
        "guest-#{number}+inv-limit@example.com",
        :member,
        actor: owner
      )
    end

    :ok
  end

  step "no invitation should reach {string}", %{args: [email]} do
    Oban.drain_queue(queue: :notifications)
    refute_email_sent(to: email)
    :ok
  end

  step "I add {string} to {string} from the app", %{args: [email, group_name]} = context do
    query = """
    mutation($input: AddMemberInput!) { addMember(input: $input) { errors { code } } }
    """

    input = %{groupId: find_group(context, group_name).id, userId: find_user(context, email).id}

    response =
      Phoenix.ConnTest.build_conn()
      |> authenticated_conn(context.current_user)
      |> gql_post(query, %{input: input})
      |> Phoenix.ConnTest.json_response(200)

    Map.put(context, :app_errors, response["data"]["addMember"]["errors"])
  end

  step "the app says I've made too many requests", context do
    assert [%{"code" => "too_many_requests"}] = context.app_errors
    context
  end

  defp find_user(context, email),
    do: Enum.find(context.users, &(to_string(&1.email) == email))

  defp find_group(context, name),
    do: Enum.find(context.groups, &(to_string(&1.name) == name))
end
