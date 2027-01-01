defmodule OrganizerMembersPageSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import PhoenixTest

  alias Huddlz.Test.Helpers.FeatureUsers
  alias HuddlzWeb.ApiCase

  step "{string} is listed under {string}", %{args: [name, heading]} = context do
    assert_has(context.session, role_section(context.session, heading), text: name)

    context
  end

  step "the menu for {string} offers {string}", %{args: [name, action]} = context do
    assert_has(context.session, menu_for(name), text: action)
    context
  end

  step "the menu for {string} does not offer {string}", %{args: [name, action]} = context do
    assert_has(context.session, menu_for(name))
    refute_has(context.session, "#{menu_for(name)} button", text: action)
    context
  end

  step "there is no menu for {string}", %{args: [name]} = context do
    refute_has(context.session, menu_for(name))
    context
  end

  step "I choose {string} from the menu for {string}", %{args: [action, name]} = context do
    session =
      within(context.session, menu_for(name), fn session ->
        click_button(session, action)
      end)

    Map.merge(context, %{session: session, conn: session})
  end

  step "I confirm with {string}", %{args: [label]} = context do
    session =
      within(context.session, "[role='dialog']", fn session ->
        click_button(session, label)
      end)

    Map.merge(context, %{session: session, conn: session})
  end

  step "I remove {string} from {string} through GraphQL", %{args: [email, name]} = context do
    user = FeatureUsers.find_user!(context.users, email)
    group = Enum.find(context.groups, &(to_string(&1.name) == name))
    member = Huddlz.Communities.get_membership_in_group!(group.id, actor: user)

    mutation = """
    mutation ($id: ID!, $input: RemoveMemberInput!) {
      removeMember(id: $id, input: $input) { result { id } errors { message } }
    }
    """

    response =
      Phoenix.ConnTest.build_conn()
      |> ApiCase.authenticated_conn(context.current_user)
      |> ApiCase.gql_post(mutation, %{
        id: member.id,
        input: %{groupId: group.id, userId: user.id}
      })
      |> Phoenix.ConnTest.json_response(200)

    id = member.id

    assert %{"data" => %{"removeMember" => %{"result" => %{"id" => ^id}, "errors" => []}}} =
             response

    context
  end

  defp menu_for(name), do: ~s([role="menu"][aria-label="Options for #{name}"])

  # Resolve the roster region by its accessible heading.
  defp role_section(session, heading) do
    doc = session |> page_html() |> Floki.parse_document!()

    section =
      doc
      |> Floki.find("section[aria-labelledby]")
      |> Enum.find(fn section ->
        [id] = Floki.attribute(section, "aria-labelledby")

        doc
        |> Floki.find("##{id}")
        |> Floki.text()
        |> String.trim() == heading
      end)

    assert section, "no roster section headed #{inspect(heading)}"

    [labelled_by] = Floki.attribute(section, "aria-labelledby")
    "section[aria-labelledby='#{labelled_by}']"
  end

  defp page_html(%PhoenixTest.Live{view: view}), do: Phoenix.LiveViewTest.render(view)
  defp page_html(%PhoenixTest.Static{conn: conn}), do: conn.resp_body
end
