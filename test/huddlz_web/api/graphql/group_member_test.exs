defmodule HuddlzWeb.Api.Graphql.GroupMemberTest do
  use HuddlzWeb.ApiCase, async: true

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))

    member =
      generate(group_member(group_id: group.id, user_id: generate(user()).id, actor: owner))

    %{owner: owner, group: group, member: member}
  end

  test "the owner can promote another member", %{conn: conn, owner: owner, member: member} do
    id = member.id

    assert %{"errors" => [], "result" => %{"id" => ^id, "role" => "organizer"}} =
             change_role(authenticated_conn(conn, owner), id)
  end

  test "an organizer can remove a member and cannot promote them", %{
    conn: conn,
    owner: owner,
    group: group,
    member: member
  } do
    organizer = generate(user())

    generate(
      group_member(group_id: group.id, user_id: organizer.id, role: :organizer, actor: owner)
    )

    conn = authenticated_conn(conn, organizer)
    assert %{"result" => nil, "errors" => [_ | _]} = change_role(conn, member.id)

    id = member.id
    assert %{"errors" => [], "result" => %{"id" => ^id}} = remove_member(conn, member)
  end

  test "a regular member cannot manage another member on their roster", %{
    conn: conn,
    owner: owner,
    group: group,
    member: member
  } do
    actor = generate(user())
    generate(group_member(group_id: group.id, user_id: actor.id, actor: owner))
    conn = authenticated_conn(conn, actor)

    assert %{"result" => nil, "errors" => [_ | _]} = change_role(conn, member.id)
    assert %{"result" => nil, "errors" => [_ | _]} = remove_member(conn, member)
  end

  test "both mutations conceal a private roster from outsiders", %{conn: conn, member: member} do
    conn = authenticated_conn(conn, generate(user()))
    missing_id = Ash.UUID.generate()

    hidden = %{"result" => nil, "errors" => [%{"code" => "not_found"}]}

    assert change_role(conn, member.id) == hidden
    assert change_role(conn, missing_id) == hidden
    assert remove_member(conn, member) == hidden
    assert remove_member(conn, %{member | id: missing_id}) == hidden
  end

  defp remove_member(conn, member) do
    mutation = """
    mutation ($id: ID!, $input: RemoveMemberInput!) {
      removeMember(id: $id, input: $input) { result { id } errors { code } }
    }
    """

    variables = %{id: member.id, input: %{groupId: member.group_id, userId: member.user_id}}
    response = conn |> gql_post(mutation, variables) |> json_response(200)
    response["data"]["removeMember"]
  end

  defp change_role(conn, id) do
    mutation = """
    mutation ($id: ID!) {
      changeMemberRole(id: $id, input: {role: "organizer"}) { result { id role } errors { code } }
    }
    """

    response = conn |> gql_post(mutation, %{id: id}) |> json_response(200)
    response["data"]["changeMemberRole"]
  end
end
