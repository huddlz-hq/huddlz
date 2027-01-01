defmodule HuddlzWeb.GroupLive.ShowTest do
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Test.Helpers.Authentication
  import Phoenix.LiveViewTest, only: [put_connect_params: 2]

  alias Huddlz.Communities

  describe "responsive group cover" do
    setup do
      owner = generate(user(role: :user))
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      %{owner: owner, group: group}
    end

    test "renders a branded fallback when no cover is available", %{conn: conn, group: group} do
      conn
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("#group-detail-hero.group-hero")
      |> assert_has("#group-detail-cover-#{group.id} [aria-hidden='true']")
      |> assert_has("#group-detail-cover-#{group.id} .group-cover-signal")
      |> refute_has("#group-detail-cover-#{group.id} .cover-image")
    end

    test "renders a decorative cover with a fallback", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, _image} =
        Communities.create_group_image(
          %{
            filename: "cover.jpg",
            content_type: "image/jpeg",
            size_bytes: 1000,
            storage_path: "/uploads/group_images/#{group.id}/cover.jpg",
            thumbnail_path: "/uploads/group_images/#{group.id}/cover_thumb.jpg",
            group_id: group.id
          },
          actor: owner
        )

      conn
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("#group-detail-cover-#{group.id}-image[aria-hidden='true'][style]")
      |> assert_has("#group-detail-cover-#{group.id} .group-cover-fallback")
    end
  end

  describe "page layout" do
    setup do
      owner = generate(user(role: :user))

      group =
        generate(
          group(
            owner_id: owner.id,
            is_public: true,
            name: "Phoenix Elixir",
            location: "Phoenix, AZ",
            actor: owner
          )
        )

      %{owner: owner, group: group}
    end

    test "stacks the cover above the title with a visibility pill and meta", %{
      conn: conn,
      group: group
    } do
      conn
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("header#group-detail-hero.group-hero .hero-media .group-cover--hero")
      |> assert_has("header#group-detail-hero .hero-content .pill", text: "Public group")
      |> assert_has("header#group-detail-hero .hero-content h1", text: "Phoenix Elixir")
      |> assert_has(".group-hero-meta .group-hero-location", text: "Phoenix, AZ")
      |> assert_has(".group-hero-meta .meta-item", text: "1 member")
      |> refute_has(".huddl-side h3", text: "This group")
    end

    test "groups the owner's actions in the side panel", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      conn
      |> login(owner)
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has(".side-actions .role-pill .pill", text: "Owner")
      |> assert_has(
        ".side-actions a.side-actions-primary[href='/groups/#{group.slug}/huddlz/new']",
        text: "Schedule a huddl"
      )
      |> assert_has(".side-actions-row a[href='/organize/#{group.slug}/settings']",
        text: "Group settings"
      )
      |> assert_has(".side-actions-row a[href='/groups/#{group.slug}/locations']",
        text: "Address book"
      )
    end

    test "shows an empty state until the group has an upcoming huddl", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      conn
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("#group-huddl-grid-empty.empty-state h3", text: "Nothing scheduled")
      |> assert_has("#group-huddl-grid-empty p", text: "No upcoming huddlz scheduled.")
      |> refute_has("#group-huddl-grid-empty a")
      |> assert_has(".group-huddlz .list-head h2", text: "Huddlz")
      |> assert_has(".group-huddlz .list-head .filters .chip.is-active", text: "Upcoming")

      generate(huddl(group_id: group.id, creator_id: owner.id, is_private: false, actor: owner))

      conn
      |> visit(~p"/groups/#{group.slug}")
      |> refute_has("#group-huddl-grid-empty")
      |> assert_has("#group-huddl-grid .card", count: 1)
    end

    test "invites someone who can schedule to fill the empty grid", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      conn
      |> login(owner)
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("#group-huddl-grid-empty p", text: "Members will see your next huddl here.")
      |> assert_has("a[href='/groups/#{group.slug}/huddlz/new']",
        text: "Schedule a huddl",
        count: 1
      )
    end

    test "huddl cards fall back to the group's initials without a cover", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      bare =
        generate(huddl(group_id: group.id, creator_id: owner.id, is_private: false, actor: owner))

      pictured =
        generate(huddl(group_id: group.id, creator_id: owner.id, is_private: false, actor: owner))

      Huddlz.Communities.HuddlCoverImage
      |> Ash.Changeset.for_create(:create, %{
        filename: "cover.jpg",
        content_type: "image/jpeg",
        size_bytes: 123,
        storage_path: "/uploads/huddl_cover_images/#{pictured.id}/cover.jpg",
        thumbnail_path: "/uploads/huddl_cover_images/#{pictured.id}/cover_thumb.jpg",
        huddl_id: pictured.id
      })
      |> Ash.create!(authorize?: false)

      bare_card = ~s(#group-huddl-grid .card[href="/groups/#{group.slug}/huddlz/#{bare.id}"])

      pictured_card =
        ~s(#group-huddl-grid .card[href="/groups/#{group.slug}/huddlz/#{pictured.id}"])

      conn
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("#{bare_card} .card-cover-fallback", text: "PE", exact: true)
      |> refute_has("#{bare_card} .cover-image")
      |> assert_has("#{pictured_card} #group-huddl-card-cover-#{pictured.id}.cover-image")
      |> refute_has("#{pictured_card} .card-cover-fallback")
    end
  end

  describe "membership action buttons" do
    setup do
      owner = generate(user(role: :user))

      group =
        generate(
          group(
            owner_id: owner.id,
            is_public: true,
            name: "Membership Test Group",
            actor: owner
          )
        )

      %{owner: owner, group: group}
    end

    test "join button shows a pending state while submitting", %{conn: conn, group: group} do
      visitor = generate(user(role: :user))

      conn
      |> login(visitor)
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has("button[phx-disable-with='Joining...']", text: "Join group")
    end

    test "leave button opens an in-app confirmation without changing membership", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      member = generate(user(role: :user))

      generate(
        group_member(
          group_id: group.id,
          user_id: member.id,
          role: :member,
          actor: owner
        )
      )

      session =
        conn
        |> login(member)
        |> visit(~p"/groups/#{group.slug}")
        |> refute_has("button[data-confirm]", text: "Leave group")
        |> click_button("Leave group")
        |> assert_has("#leave-group-dialog [role='dialog']")
        |> assert_has("#leave-group-dialog-title", text: "Leave Membership Test Group?")
        |> assert_has("#leave-group-dialog", text: "member roster")
        |> assert_has("#leave-group-dialog", text: "Groups")
        |> assert_has("#leave-group-dialog", text: "notifications")
        |> assert_has(
          "#leave-group-dialog-container[phx-key='escape'][phx-window-keydown][phx-click-away]"
        )
        |> assert_has("#leave-group-dialog-cancel", text: "Cancel")

      session
      |> within("#leave-group-dialog", fn session ->
        click_button(session, "Cancel")
      end)
      |> refute_has("#leave-group-dialog")
      |> assert_has("button", text: "Leave group")
    end

    test "confirming leave updates the group page and Groups", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      member = generate(user(role: :user))

      generate(
        group_member(
          group_id: group.id,
          user_id: member.id,
          role: :member,
          actor: owner
        )
      )

      conn
      |> login(member)
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has(".group-hero", text: "2 members")
      |> click_button("Leave group")
      |> within("#leave-group-dialog", fn session ->
        click_button(session, "Yes, leave group")
      end)
      |> assert_has("*", text: "You left the group.")
      |> assert_has(".group-hero", text: "1 member")
      |> refute_has("button", text: "Leave group")
      |> assert_has("button", text: "Join group")
      |> visit(~p"/groups")
      |> refute_has("*", text: "Membership Test Group")
    end

    test "joining updates the member count without a refresh", %{
      conn: conn,
      group: group
    } do
      visitor = generate(user(role: :user))

      conn
      |> login(visitor)
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has(".group-hero", text: "1 member")
      |> click_button("Join group")
      |> assert_has("*", text: "You're in! Welcome to the group.")
      |> assert_has(".group-hero", text: "2 members")
    end

    test "owner cannot open the leave dialog", %{conn: conn, owner: owner, group: group} do
      conn
      |> login(owner)
      |> visit(~p"/groups/#{group.slug}")
      |> refute_has("button", text: "Leave group")
      |> refute_has("#leave-group-dialog")
    end
  end

  describe "calendar" do
    test "the address of a day names its month, which may be another for who follows it", %{
      conn: conn
    } do
      group = generate(group(actor: generate(user())))
      today = eastern_today()

      conn
      |> visit(~p"/groups/#{group.slug}?tab=calendar")
      |> click_link("#calendar-day-link-#{today}", to_string(today.day))
      |> assert_path(~p"/groups/#{group.slug}",
        query_params: %{
          tab: "calendar",
          month: Calendar.strftime(today, "%Y-%m"),
          day: to_string(today)
        }
      )
      |> click_link("Close")
      |> assert_path(~p"/groups/#{group.slug}", query_params: %{tab: "calendar"})
    end

    test "a far-off huddl is dated by the day it is under, not by the viewer's day", %{
      conn: conn
    } do
      owner = generate(user())
      group = generate(group(actor: owner))
      day = Date.add(eastern_today(), 60)
      # Past midnight in New York.
      starts_at =
        day |> DateTime.new!(~T[22:30:00], "America/Phoenix") |> DateTime.shift_zone!("Etc/UTC")

      huddl =
        generate(
          past_huddl(
            group_id: group.id,
            creator_id: owner.id,
            is_private: false,
            starts_at: starts_at,
            ends_at: DateTime.add(starts_at, 1, :hour),
            time_zone: "America/Phoenix"
          )
        )

      query = %{tab: "calendar", month: Calendar.strftime(day, "%Y-%m"), day: to_string(day)}

      conn
      |> put_connect_params(%{"timezone" => "America/New_York"})
      |> visit(~p"/groups/#{group.slug}?#{query}")
      |> assert_has("[role=dialog] a", text: to_string(huddl.title))
      |> assert_has("[role=dialog] a", text: Calendar.strftime(day, "%b %d, %Y"))
    end
  end

  describe "share links" do
    test "sidebar share section offers a mailto email link and a QR code modal", %{
      conn: conn
    } do
      owner = generate(user(role: :user))

      group =
        generate(
          group(
            owner_id: owner.id,
            is_public: true,
            name: "Share Test Group",
            actor: owner
          )
        )

      group_url = HuddlzWeb.Endpoint.url() <> ~p"/groups/#{group.slug}"

      conn
      |> visit(~p"/groups/#{group.slug}")
      |> assert_has(".huddl-side h3", text: "Share")
      |> assert_has("#share-group-modal-email[href^='mailto:?subject=Share%20Test%20Group']")
      |> assert_has("#share-group-modal-open[phx-click*='share-group-modal']")
      |> assert_has("#share-group-modal-url[value='#{group_url}']")
      |> assert_has("#share-group-modal-copy", text: "Copy link")
      |> assert_has("#share-group-modal .qr-frame svg")
    end
  end
end
