defmodule HuddlzWeb.GroupEditLinkTest do
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Generator

  describe "Group settings link on show page" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))

      group =
        generate(
          group(
            name: "Edit Link Test Group",
            slug: "edit-link-test-group",
            is_public: true,
            actor: owner
          )
        )

      %{owner: owner, member: member, group: group}
    end

    test "owner sees Group settings link", %{conn: conn, owner: owner, group: group} do
      conn
      |> login(owner)
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("a", text: "Group settings")
      |> click_link("Group settings")
      |> assert_has("h1", text: "Group settings")
    end

    test "non-owner does not see Group settings link", %{
      conn: conn,
      member: member,
      group: group
    } do
      conn
      |> login(member)
      |> visit(~p"/groups/#{group.slug}")
      |> refute_has("a", text: "Group settings")
    end

    test "Group settings button is no longer a modal trigger", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      # Verify the old modal-related attributes are gone
      conn
      |> login(owner)
      |> visit(~p"/groups/#{group.slug}")
      |> refute_has("button[phx-click='open_edit_modal']")
      |> refute_has("#edit-group-modal")
    end
  end
end
