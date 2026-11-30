defmodule AddressBookApiSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import HuddlzWeb.ApiCase
  import Phoenix.ConnTest

  alias Huddlz.Communities.GroupLocation

  require Ash.Query

  @address "412 Maple Street, Portland, OR"

  step "a {string} group with {string} saved in its address book",
       %{args: [visibility, name]} = context do
    owner = generate(user())
    organizer = generate(user())
    member = generate(user())

    {group, _memberships} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: visibility == "public"],
        members: [%{user: organizer, role: :organizer}, %{user: member, role: :member}]
      )

    entry =
      generate(group_location(group_id: group.id, actor: owner, name: name, address: @address))

    Map.merge(context, %{
      address_book_group: group,
      address_book_entry: entry,
      address_book_people: %{
        "the owner" => owner,
        "an organizer" => organizer,
        "a member" => member
      }
    })
  end

  step "{string} lists the group's address book through {string}",
       %{args: [viewer, api]} = context do
    response = list_address_book(conn_for(context, viewer), context.address_book_group.id, api)

    Map.merge(context, %{address_book_response: response, address_book_api: api})
  end

  step "{string} renames that address book location to {string} through {string}",
       %{args: [viewer, name, api]} = context do
    response = rename_entry(conn_for(context, viewer), context.address_book_entry.id, name, api)

    Map.merge(context, %{rename_response: response, address_book_api: api})
  end

  step "the rename is refused", context do
    assert rename_refused?(context.address_book_api, context.rename_response)

    context
  end

  step "the address book lists {string}", %{args: [name]} = context do
    assert [%{"name" => ^name, "address" => @address}] = listed_entries(context)

    context
  end

  step "the address book lists nothing", context do
    assert listed_entries(context) == []
    refute context.address_book_response.resp_body =~ to_string(context.address_book_entry.name)
    refute context.address_book_response.resp_body =~ @address

    context
  end

  step "the owner sees that address book location named {string}", %{args: [name]} = context do
    owner = Map.fetch!(context.address_book_people, "the owner")

    assert [%{name: ^name}] =
             GroupLocation
             |> Ash.Query.for_read(:by_group, %{group_id: context.address_book_group.id})
             |> Ash.read!(actor: owner)

    context
  end

  # A member is answered as if the location were not there.
  defp rename_refused?("JSON:API", response), do: response.status == 404

  defp rename_refused?("GraphQL", response) do
    case json_response(response, 200) do
      %{"data" => %{"updateGroupLocation" => %{"result" => nil, "errors" => [_ | _]}}} -> true
      %{"data" => %{"updateGroupLocation" => nil}, "errors" => [_ | _]} -> true
      _renamed_or_malformed -> false
    end
  end

  defp conn_for(_context, "a visitor"), do: build_conn()

  defp conn_for(_context, "a nonmember"),
    do: authenticated_conn(build_conn(), generate(user()))

  defp conn_for(context, viewer),
    do: authenticated_conn(build_conn(), Map.fetch!(context.address_book_people, viewer))

  defp list_address_book(conn, group_id, "JSON:API") do
    dispatch(conn, HuddlzWeb.Endpoint, :get, "/api/json/group_locations/by_group", %{
      "group_id" => group_id
    })
  end

  defp list_address_book(conn, group_id, "GraphQL") do
    gql_post(
      conn,
      "query ($groupId: ID!) { groupLocations(groupId: $groupId) { id name address } }",
      %{"groupId" => group_id}
    )
  end

  defp rename_entry(conn, id, name, "JSON:API") do
    conn
    |> Plug.Conn.put_req_header("content-type", "application/vnd.api+json")
    |> dispatch(HuddlzWeb.Endpoint, :patch, "/api/json/group_locations/#{id}", %{
      "data" => %{"type" => "group_location", "attributes" => %{"name" => name}}
    })
  end

  defp rename_entry(conn, id, name, "GraphQL") do
    gql_post(
      conn,
      """
      mutation ($id: ID!, $input: UpdateGroupLocationInput) {
        updateGroupLocation(id: $id, input: $input) { result { id name } errors { message } }
      }
      """,
      %{"id" => id, "input" => %{"name" => name}}
    )
  end

  defp listed_entries(%{address_book_api: "JSON:API", address_book_response: response}) do
    body = json_response(response, 200)
    refute Map.has_key?(body, "errors")
    Enum.map(body["data"], & &1["attributes"])
  end

  defp listed_entries(%{address_book_api: "GraphQL", address_book_response: response}) do
    body = json_response(response, 200)
    refute Map.has_key?(body, "errors")
    Enum.map(body["data"]["groupLocations"], &Map.take(&1, ["name", "address"]))
  end
end
