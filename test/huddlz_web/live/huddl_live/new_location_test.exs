defmodule HuddlzWeb.HuddlLive.NewLocationTest do
  @moduledoc """
  Tests for the "Add new address" modal in the huddl creation form.
  """
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Generator
  import Huddlz.Test.Helpers.LocationSelection
  import Phoenix.LiveViewTest

  describe "add new address modal from huddl form" do
    setup do
      owner = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      %{owner: owner, group: group}
    end

    test "modal renders at the correct route", %{conn: conn, owner: owner, group: group} do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new/locations/new")

      assert has_element?(view, "#new-location-modal")
      assert has_element?(view, "#new-location-modal .modal-backdrop")
      assert has_element?(view, "#new-location-modal .modal-panel button.modal-close")
      assert has_element?(view, "h2", "Add New Address")
    end

    test "modal contains autocomplete inside a form", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new/locations/new")

      assert has_element?(
               view,
               "form#new-location-form[phx-change] [data-testid='location-input']"
             )
    end

    test "save button is disabled until a location is selected", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new/locations/new")

      # Save button should be disabled initially
      assert has_element?(view, "button[disabled]", "Save address")
    end

    test "selecting an address enables save and pre-populates name", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new/locations/new")

      # Simulate LocationAutocomplete selecting a place
      select_location(view,
        id: "modal-address-autocomplete",
        display_text: "500 E Cesar Chavez St, Austin, TX",
        main_text: "Austin Convention Center"
      )

      html = render(view)

      # Name should be pre-populated from main_text
      assert html =~ "Austin Convention Center"

      # Save button should no longer be disabled
      refute has_element?(view, "button[disabled]", "Save address")
    end

    test "saving creates location and returns to huddl form", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new/locations/new")

      # Simulate selecting an address
      select_location(view,
        id: "modal-address-autocomplete",
        display_text: "500 E Cesar Chavez St, Austin, TX",
        main_text: "Convention Center"
      )

      # Submit the form
      view
      |> element("#new-location-form")
      |> render_submit()

      # Should patch back to the huddl form (not redirect)
      assert_patch(view, ~p"/groups/#{group.slug}/huddlz/new")

      # Verify the location was actually created
      {:ok, locations} =
        Huddlz.Communities.list_group_locations(group.id, actor: owner)

      assert length(locations) == 1
      assert hd(locations).name == "Convention Center"
      assert hd(locations).address == "500 E Cesar Chavez St, Austin, TX"
    end

    for mode <- [:new, :edit] do
      @mode mode
      test "#{mode} huddl address dialog saves the address from the final submission", %{
        conn: conn,
        owner: owner,
        group: group
      } do
        path =
          case @mode do
            :new ->
              ~p"/groups/#{group.slug}/huddlz/new/locations/new"

            :edit ->
              huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
              ~p"/groups/#{group.slug}/huddlz/#{huddl.id}/edit/locations/new"
          end

        {:ok, view, _html} = conn |> login(owner) |> live(path)

        select_location(view,
          id: "modal-address-autocomplete",
          display_text: "320 1st St N, Jacksonville Beach, FL",
          main_text: "Beach meeting place"
        )

        view
        |> form("#new-location-form", %{
          "location_address" => "  Suite 4B, 320 1st St N, Jacksonville Beach, FL  "
        })
        |> render_submit()

        assert has_element?(
                 view,
                 "[data-testid='saved-location-display']",
                 "Suite 4B, 320 1st St N, Jacksonville Beach, FL"
               )

        locations = Huddlz.Communities.list_group_locations!(group.id, actor: owner)
        location = Enum.find(locations, &(&1.name == "Beach meeting place"))
        assert location.address == "Suite 4B, 320 1st St N, Jacksonville Beach, FL"
      end
    end

    test "cancel returns to huddl form without creating a location", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new/locations/new")

      # Click the modal's cancel link (use the one inside the modal form)
      view
      |> element("#new-location-modal a", "Cancel")
      |> render_click()

      assert_patch(view, ~p"/groups/#{group.slug}/huddlz/new")

      # No locations should have been created
      {:ok, locations} =
        Huddlz.Communities.list_group_locations(group.id, actor: owner)

      assert locations == []
    end
  end

  describe "add new address while copying a huddl" do
    setup %{conn: conn} do
      owner = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      source = generate(huddl(title: "Hands-on with Ash", group_id: group.id, actor: owner))
      other = generate(huddl(title: "LiveView patterns", group_id: group.id, actor: owner))
      copy_path = ~p"/groups/#{group.slug}/huddlz/new?copy=#{source.id}"
      {:ok, view, _html} = conn |> login(owner) |> live(copy_path)

      %{
        owner: owner,
        group: group,
        source: source,
        other: other,
        view: view,
        copy_path: copy_path
      }
    end

    # A page mounted again from any of these addresses, as after a reconnect,
    # asks for the same copy again.
    test "cancelling keeps the copied huddl in the page's address", context do
      %{view: view, group: group, source: source, copy_path: copy_path} = context

      view |> element("a", "Add new address") |> render_click()
      assert_patch(view, ~p"/groups/#{group.slug}/huddlz/new/locations/new?copy=#{source.id}")

      view |> element("#new-location-modal a", "Cancel") |> render_click()
      assert_patch(view, copy_path)
      assert has_element?(view, "h2", "Copied from “Hands-on with Ash”")
    end

    test "saving an address keeps the copied huddl in the page's address", context do
      %{view: view, copy_path: copy_path} = context

      view |> element("a", "Add new address") |> render_click()

      select_location(view,
        id: "modal-address-autocomplete",
        display_text: "500 E Cesar Chavez St, Austin, TX",
        main_text: "Convention Center"
      )

      view |> element("#new-location-form") |> render_submit()

      assert_patch(view, copy_path)
      assert has_element?(view, "h2", "Copied from “Hands-on with Ash”")
      assert has_element?(view, "[data-testid='saved-location-display']", "Convention Center")
    end

    test "an address naming another huddl does not switch an open copy", context do
      %{view: view, group: group, source: source, other: other} = context
      other_path = ~p"/groups/#{group.slug}/huddlz/new?copy=#{other.id}"

      html = render_patch(view, other_path)
      assert_patch(view, other_path)

      assert html =~ "Copied from “Hands-on with Ash”"
      refute html =~ "LiveView patterns"

      view |> element("a", "Add new address") |> render_click()
      assert_patch(view, ~p"/groups/#{group.slug}/huddlz/new/locations/new?copy=#{source.id}")
    end

    test "a reconnect puts the address chosen for the copy back", context do
      %{owner: owner, group: group, source: source} = context

      chosen =
        generate(group_location(group_id: group.id, actor: owner, name: "Beach meeting place"))

      # The page as a reconnect mounts it again, with the address in its book.
      {:ok, view, _html} = live(login(build_conn(), owner), context.copy_path)
      refute has_element?(view, "[data-testid='saved-location-display']", "Beach meeting place")

      render_change(view, "recover", %{
        "copy" => source.id,
        "location" => chosen.id,
        "form" => %{"title" => "Hands-on, round two"}
      })

      assert has_element?(view, "[data-testid='saved-location-display']", "Beach meeting place")
      assert has_element?(view, "h2", "Copied from “Hands-on with Ash”")
    end

    test "a reconnect takes back only an address from the group's address book", context do
      %{view: view, owner: owner, source: source} = context

      elsewhere = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      foreign = generate(group_location(group_id: elsewhere.id, actor: owner, name: "Elsewhere"))

      render_change(view, "recover", %{
        "copy" => source.id,
        "location" => foreign.id,
        "form" => %{"title" => "Hands-on, round two"}
      })

      refute render(view) =~ "Elsewhere"
    end
  end
end
