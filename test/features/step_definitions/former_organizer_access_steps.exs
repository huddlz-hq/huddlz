defmodule FormerOrganizerAccessSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import HuddlzWeb.ApiCase
  import Phoenix.ConnTest

  alias Huddlz.Communities

  step "I created a draft huddl as an organizer of a {word} group",
       %{args: [visibility]} = context do
    organizer_with_huddl(context, visibility, draft: true)
  end

  step "I created a huddl as an organizer of a {word} group", %{args: [visibility]} = context do
    organizer_with_huddl(context, visibility, draft: false)
  end

  step "I created a draft huddl as the owner of a private group", context do
    me = generate(user())
    successor = generate(user())

    {group, _memberships} =
      generate_group_with_members(
        owner: me,
        group: [is_public: false],
        members: [%{user: successor, role: :organizer}]
      )

    huddl = generate(huddl(group_id: group.id, actor: me, draft: true))

    Map.merge(context, %{
      created_huddl: huddl,
      created_group: group,
      created_owner: me,
      created_successor: successor,
      me: me,
      conn: authenticated_conn(context.conn, me)
    })
  end

  step "I have since transferred the group to another organizer", context do
    Communities.transfer_group_ownership!(context.created_group, context.created_successor.id,
      actor: context.me
    )

    context
  end

  step "I withdrew my RSVP to the huddl I created", context do
    Communities.cancel_rsvp_huddl!(context.created_huddl, actor: context.me)
    context
  end

  step "the owner cancelled the huddl I created because {string}", %{args: [reason]} = context do
    cancelled =
      Communities.cancel_huddl!(context.created_huddl, reason, %{}, actor: context.created_owner)

    Map.put(context, :created_huddl, cancelled)
  end

  step "the owner has since made me a member", context do
    Communities.change_member_role!(context.my_membership, :member, actor: context.created_owner)
    context
  end

  step "the owner has since removed me from the group", context do
    Communities.remove_member!(
      context.my_membership,
      context.created_group.id,
      context.me.id,
      actor: context.created_owner
    )

    context
  end

  step "I read the huddl I created through {string}", %{args: [api]} = context do
    Map.merge(context, %{
      created_response: read_huddl(context.conn, context.created_huddl.id, api),
      created_api: api
    })
  end

  step "the API does not reveal the huddl I created", context do
    assert read_result(context) == :not_found
    refute context.created_response.resp_body =~ context.created_huddl.title
    context
  end

  step "the API shows the huddl I created as a draft", context do
    assert %{status: "draft"} = read_result(context)
    context
  end

  step "the API shows the huddl I created as cancelled without a reason", context do
    assert %{status: "cancelled", cancellation_reason: nil} = read_result(context)
    refute context.created_response.resp_body =~ context.created_huddl.cancellation_reason
    context
  end

  step "the API shows the huddl I created as cancelled because {string}",
       %{args: [reason]} = context do
    assert %{status: "cancelled", cancellation_reason: ^reason} = read_result(context)
    context
  end

  defp organizer_with_huddl(context, visibility, huddl_opts) do
    owner = generate(user())
    me = generate(user())

    {group, [membership]} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: visibility == "public"],
        members: [%{user: me, role: :organizer}]
      )

    huddl = generate(huddl([group_id: group.id, actor: me] ++ huddl_opts))

    Map.merge(context, %{
      created_huddl: huddl,
      created_group: group,
      created_owner: owner,
      my_membership: membership,
      me: me,
      conn: authenticated_conn(context.conn, me)
    })
  end

  defp read_huddl(conn, id, "JSON:API") do
    dispatch(conn, HuddlzWeb.Endpoint, :get, "/api/json/huddlz/#{id}", %{})
  end

  defp read_huddl(conn, id, "GraphQL") do
    gql_post(conn, ~s|{ getHuddl(id: "#{id}") { id title status cancellationReason } }|)
  end

  defp read_result(%{created_api: "JSON:API", created_response: %{status: 404} = conn}) do
    assert [%{"code" => "not_found"}] = json_response(conn, 404)["errors"]
    :not_found
  end

  defp read_result(%{created_api: "JSON:API", created_response: conn}) do
    attributes = json_response(conn, 200)["data"]["attributes"]

    %{status: attributes["status"], cancellation_reason: attributes["cancellation_reason"]}
  end

  defp read_result(%{created_api: "GraphQL", created_response: conn}) do
    case json_response(conn, 200)["data"]["getHuddl"] do
      nil ->
        :not_found

      huddl ->
        %{
          status: String.downcase(huddl["status"]),
          cancellation_reason: huddl["cancellationReason"]
        }
    end
  end
end
