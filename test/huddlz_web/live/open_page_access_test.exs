defmodule HuddlzWeb.OpenPageAccessTest do
  @moduledoc """
  A page that is already open follows the person's current access: it visits
  itself again when that access changes, so its own mount decides afresh.
  """
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.MembershipEvents

  @password "Password123!"
  @new_password "NewPassword456!"

  defp open(user, path) do
    {:ok, view, _html} = build_conn() |> login(user) |> live(path)
    view
  end

  defp change_password!(user) do
    user
    |> Ash.Changeset.for_update(
      :change_password,
      %{
        current_password: @password,
        password: @new_password,
        password_confirmation: @new_password
      },
      actor: user
    )
    |> Ash.update!()
  end

  # A page works through its other refreshes before it reaches the signal.
  defp assert_revisits(view, path), do: assert_redirect(view, path, 1_000)

  describe "an account role change" do
    setup do
      %{
        admin: generate(user(role: :admin)),
        other_admin: generate(user(role: :admin)),
        person: generate(user(role: :user))
      }
    end

    for path <- [
          "/admin",
          "/admin/users",
          "/admin/users?scope=suspended",
          "/admin/reports",
          "/admin/outside"
        ] do
      test "sends an open #{path} back through its own door", ctx do
        view = open(ctx.admin, unquote(path))

        Accounts.update_role!(ctx.admin, :user, actor: ctx.other_admin)

        assert_revisits(view, unquote(path))

        assert {:error, {:redirect, %{to: "/agenda"}}} =
                 build_conn() |> login(ctx.admin) |> live(unquote(path))
      end
    end

    test "reaches a page open outside the admin area", ctx do
      view = open(ctx.person, "/profile")

      Accounts.update_role!(ctx.person, :admin, actor: ctx.admin)

      assert_revisits(view, "/profile")
    end

    test "leaves everyone else's pages alone", ctx do
      view = open(ctx.other_admin, "/admin/users")

      Accounts.update_role!(ctx.person, :admin, actor: ctx.admin)

      refute_redirected(view)
      assert render(view) =~ "People"
    end
  end

  describe "a new password" do
    setup do
      user =
        generate(user_with_password(password: @password))
        |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

      %{user: user}
    end

    for path <- ["/agenda", "/profile", "/profile/api-keys", "/groups", "/watch"] do
      test "sends an open #{path} back through its own door", %{user: user} do
        conn = login(build_conn(), user)
        {:ok, view, _html} = live(conn, unquote(path))

        change_password!(user)

        assert_revisits(view, unquote(path))
        assert {:error, {:redirect, %{to: "/sign-in" <> _}}} = live(conn, unquote(path))
      end
    end

    test "leaves the page that changed it where it is", %{user: user} do
      view = open(user, "/profile")

      html =
        view
        |> form("#password-form", %{
          "form" => %{
            "current_password" => @password,
            "password" => @new_password,
            "password_confirmation" => @new_password
          }
        })
        |> render_submit()

      assert html =~ "Password changed."
      refute_redirected(view)
    end
  end

  describe "a group role change" do
    setup do
      owner = generate(user())
      organizer = generate(user())
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      membership =
        generate(
          group_member(group_id: group.id, user_id: organizer.id, role: :organizer, actor: owner)
        )

      generate(
        group_location(
          group_id: group.id,
          actor: owner,
          name: "Clubhouse",
          address: "1 Hidden Lane, Austin, TX"
        )
      )

      huddl = generate(huddl(group_id: group.id, creator_id: owner.id))

      %{owner: owner, organizer: organizer, group: group, membership: membership, huddl: huddl}
    end

    defp organizer_pages(%{group: group, huddl: huddl}) do
      [
        "/groups/#{group.slug}/huddlz/new",
        "/groups/#{group.slug}/huddlz/new/locations/new",
        "/groups/#{group.slug}/huddlz/#{huddl.id}/edit",
        "/groups/#{group.slug}/locations"
      ]
    end

    test "turns a demoted organizer away from each organizer page they had open", ctx do
      views = for path <- organizer_pages(ctx), do: {path, open(ctx.organizer, path)}

      Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)

      for {path, view} <- views do
        # The page that held the address book is gone, not just out of date.
        ref = Process.monitor(view.pid)
        assert_revisits(view, path)
        assert_receive {:DOWN, ^ref, :process, _pid, _reason}

        assert {:error,
                {:redirect, %{to: to, flash: %{"error" => "You don't have permission" <> _}}}} =
                 build_conn() |> login(ctx.organizer) |> live(path)

        refute to == path
      end
    end

    test "reloads a page the person may still see", ctx do
      path = "/groups/#{ctx.group.slug}"
      view = open(ctx.organizer, path)

      Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)

      assert_revisits(view, path)
      assert {:ok, _view, _html} = build_conn() |> login(ctx.organizer) |> live(path)
    end

    # The server never sees a fragment. The browser is told the visit is
    # coming so it can keep its own, and the visit goes ahead regardless.
    test "tells the browser a visit is coming, and sends the page without waiting", ctx do
      path = "/groups/#{ctx.group.slug}"
      view = open(ctx.organizer, path)
      ref = Process.monitor(view.pid)

      Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)

      assert_push_event(view, "revisit", %{})
      assert_revisits(view, path)
      assert_receive {:DOWN, ^ref, :process, _pid, _reason}
    end

    # What these list may be the group's, so they are read again.
    for path <- [
          "/agenda",
          "/calendar/month",
          "/discover",
          "/groups",
          "/notifications",
          "/organize"
        ] do
      test "reloads an open #{path}", ctx do
        view = open(ctx.organizer, unquote(path))

        Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)

        assert_revisits(view, unquote(path))
      end
    end

    test "reloads the admin pages, which may name the group", ctx do
      admin = generate(user(role: :admin))

      membership =
        generate(group_member(group_id: ctx.group.id, user_id: admin.id, actor: ctx.owner))

      paths = ["/admin", "/admin/users", "/admin/reports"]
      views = for path <- paths, do: {path, open(admin, path)}

      Communities.remove_member!(membership, ctx.group.id, admin.id, actor: ctx.owner)

      for {path, view} <- views, do: assert_revisits(view, path)
    end

    test "reloads an open invitation to the group", ctx do
      member = generate(user())
      group = generate(group(is_public: false, owner_id: ctx.owner.id, actor: ctx.owner))

      invitation = Communities.invite_to_group!(group.id, member.id, :organizer, actor: ctx.owner)

      membership =
        generate(group_member(group_id: group.id, user_id: member.id, actor: ctx.owner))

      view = open(member, "/invitations/#{invitation.id}")

      Communities.remove_member!(membership, group.id, member.id, actor: ctx.owner)

      assert_revisits(view, "/invitations/#{invitation.id}")
    end

    test "leaves pages about something else alone", ctx do
      other = generate(group(is_public: true, owner_id: ctx.organizer.id, actor: ctx.organizer))
      huddl = generate(huddl(group_id: other.id, creator_id: ctx.organizer.id))

      views =
        for path <- [
              "/groups/new",
              "/organize/#{other.slug}/settings",
              "/groups/#{other.slug}/huddlz/#{huddl.id}/edit",
              "/groups/#{other.slug}/huddlz/#{huddl.id}",
              "/profile/api-keys"
            ],
            do: open(ctx.organizer, path)

      Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)

      for view <- views do
        # Answered after the change was heard, so a visit would have begun.
        render(view)
        refute_redirected(view)
      end
    end

    test "keeps the person on the page of results they were on", ctx do
      for _ <- 1..21 do
        group = generate(group(is_public: true, owner_id: ctx.owner.id, actor: ctx.owner))
        generate(group_member(group_id: group.id, user_id: ctx.organizer.id, actor: ctx.owner))
      end

      path = "/groups?page=2"
      view = open(ctx.organizer, path)

      Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)

      assert_revisits(view, path)
    end

    test "keeps both people on their page of results when ownership moves", ctx do
      for _ <- 1..21 do
        group = generate(group(is_public: true, owner_id: ctx.owner.id, actor: ctx.owner))
        generate(group_member(group_id: group.id, user_id: ctx.organizer.id, actor: ctx.owner))
      end

      path = "/groups?page=2"
      former_owner_view = open(ctx.owner, path)
      new_owner_view = open(ctx.organizer, path)

      Communities.transfer_group_ownership!(ctx.group, ctx.organizer.id, actor: ctx.owner)

      assert_revisits(new_owner_view, path)
      assert_revisits(former_owner_view, path)
    end

    test "leaves both people's pages alone when a handover is rolled back", ctx do
      former_owner_view = open(ctx.owner, "/groups")
      new_owner_view = open(ctx.organizer, "/groups/#{ctx.group.slug}")
      :ok = MembershipEvents.subscribe(ctx.group.id)

      assert {:error, _rolled_back} =
               Ash.transact([Communities.Group, Communities.GroupMember], fn ->
                 Communities.transfer_group_ownership!(ctx.group, ctx.organizer.id,
                   actor: ctx.owner
                 )

                 {:error, :rolled_back}
               end)

      refute_redirected(former_owner_view)
      refute_redirected(new_owner_view)
      # Nothing asked the pages to refresh in place either.
      refute_received {:group_membership_changed, _}
    end

    test "reaches both people when ownership moves", ctx do
      path = "/groups/#{ctx.group.slug}"
      new_owner_view = open(ctx.organizer, path)

      Communities.transfer_group_ownership!(ctx.group, ctx.organizer.id, actor: ctx.owner)

      assert_revisits(new_owner_view, path)
    end

    test "reaches the person's pages when they leave from somewhere else", ctx do
      path = "/groups/#{ctx.group.slug}/locations"
      view = open(ctx.organizer, path)

      :ok = Communities.leave_group(ctx.membership, actor: ctx.organizer)

      assert_revisits(view, path)
    end

    test "leaves the page a person leaves the group from where it is", ctx do
      member = generate(user())
      generate(group_member(group_id: ctx.group.id, user_id: member.id, actor: ctx.owner))
      view = open(member, "/groups/#{ctx.group.slug}")

      render_click(view, "open_leave_dialog", %{})
      html = render_click(view, "leave_group", %{})

      assert html =~ "You left the group."
      refute_redirected(view)
    end

    test "turns a removed member away from an open page", ctx do
      member = generate(user())
      generate(group_member(group_id: ctx.group.id, user_id: member.id, actor: ctx.owner))
      path = "/groups/#{ctx.group.slug}"
      view = open(member, path)

      membership = Communities.get_group_member!(ctx.group.id, member.id, authorize?: false)
      Communities.remove_member!(membership, ctx.group.id, member.id, actor: ctx.owner)

      assert_revisits(view, path)
    end

    test "turns an organizer away from an open page when the group is permanently deleted",
         ctx do
      Communities.cancel_huddl!(ctx.huddl, nil, actor: ctx.owner)
      path = "/groups/#{ctx.group.slug}/locations"
      view = open(ctx.organizer, path)

      Communities.destroy_group!(ctx.group, actor: ctx.owner)

      assert_revisits(view, path)
      assert {:error, {_kind, _to}} = build_conn() |> login(ctx.organizer) |> live(path)
    end

    test "takes a permanently deleted group out of the sidebar of any other page", ctx do
      Communities.cancel_huddl!(ctx.huddl, nil, actor: ctx.owner)
      view = open(ctx.organizer, "/profile")
      assert has_element?(view, "#mobile-navigation-drawer", to_string(ctx.group.name))

      Communities.destroy_group!(ctx.group, actor: ctx.owner)

      refute has_element?(view, "#mobile-navigation-drawer", to_string(ctx.group.name))
      refute_redirected(view)
    end

    # The Social page also follows the group itself, and a group that is gone
    # would move it on with a note about access. Each page visits its own
    # address first, so the note is the one a new visit gets.
    test "lets each open page of a permanently deleted group answer for itself", ctx do
      Communities.cancel_huddl!(ctx.huddl, nil, actor: ctx.owner)
      workspace = ["/organize/#{ctx.group.slug}/social", "/organize/#{ctx.group.slug}"]
      group_page = "/groups/#{ctx.group.slug}"

      views =
        for person <- [ctx.organizer, ctx.owner], path <- [group_page | workspace] do
          {person, path, open(person, path)}
        end

      Communities.destroy_group!(ctx.group, actor: ctx.owner)

      for {person, path, view} <- views do
        assert assert_revisits(view, path) == %{}
        visit = fn -> build_conn() |> login(person) |> live(path) end

        if path in workspace do
          assert {:error, {:live_redirect, %{to: "/organize", flash: %{"error" => note}}}} =
                   visit.()

          assert note == "That group doesn't exist, or you don't organize it."
        else
          assert_raise HuddlzWeb.NotFoundError, visit
        end
      end
    end

    test "leaves open pages alone when the change is rolled back", ctx do
      Communities.cancel_huddl!(ctx.huddl, nil, actor: ctx.owner)
      member = generate(user())
      generate(group_member(group_id: ctx.group.id, user_id: member.id, actor: ctx.owner))
      member_view = open(member, "/groups/#{ctx.group.slug}")
      organizer_view = open(ctx.organizer, "/groups/#{ctx.group.slug}/locations")

      membership = Communities.get_group_member!(ctx.group.id, member.id, authorize?: false)

      assert {:error, _rolled_back} =
               Ash.transact([Communities.GroupMember, Communities.Group], fn ->
                 Communities.change_member_role!(ctx.membership, :member, actor: ctx.owner)
                 Communities.remove_member!(membership, ctx.group.id, member.id, actor: ctx.owner)
                 Communities.destroy_group!(ctx.group, actor: ctx.owner)
                 {:error, :rolled_back}
               end)

      refute_redirected(member_view)
      refute_redirected(organizer_view)
    end

    test "leaves a newly added member's pages alone", ctx do
      newcomer = generate(user())
      view = open(newcomer, "/groups/#{ctx.group.slug}")

      generate(group_member(group_id: ctx.group.id, user_id: newcomer.id, actor: ctx.owner))

      refute_redirected(view)
    end
  end

  describe "an owner whose membership row is missing" do
    setup do
      owner = generate(user())
      heir = generate(user())
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      generate(group_member(group_id: group.id, user_id: heir.id, role: :organizer, actor: owner))

      Huddlz.Repo.query!("DELETE FROM group_members WHERE group_id = $1 AND user_id = $2", [
        Ecto.UUID.dump!(group.id),
        Ecto.UUID.dump!(owner.id)
      ])

      %{owner: owner, heir: heir, group: group}
    end

    test "hears a handover of their group", ctx do
      path = "/groups?filter=hosting"
      view = open(ctx.owner, path)

      Communities.transfer_group_ownership!(ctx.group, ctx.heir.id, actor: ctx.owner)

      assert_revisits(view, path)
    end

    test "hears their group being permanently deleted", ctx do
      path = "/groups?filter=hosting"
      view = open(ctx.owner, path)

      Communities.destroy_group!(ctx.group, actor: ctx.heir, authorize?: false)

      assert_revisits(view, path)
    end
  end

  describe "viewing as someone" do
    test "the sign-out page follows that person's access too", %{conn: conn} do
      admin = generate(user(role: :admin))

      person =
        generate(user_with_password(password: @password, password_confirmation: @password))

      conn = conn |> login(admin) |> post(~p"/admin/impersonations/#{person.id}")
      {:ok, view, html} = conn |> recycle() |> live("/sign-out")
      assert html =~ "Viewing huddlz as"

      change_password!(person)

      assert_revisits(view, "/sign-out")
    end

    test "the borrowed page follows that person's access", %{conn: conn} do
      admin = generate(user(role: :admin))
      owner = generate(user())
      person = generate(user())
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      membership =
        generate(
          group_member(group_id: group.id, user_id: person.id, role: :organizer, actor: owner)
        )

      conn = conn |> login(admin) |> post(~p"/admin/impersonations/#{person.id}")
      path = "/groups/#{group.slug}/locations"
      {:ok, view, html} = conn |> recycle() |> live(path)
      assert html =~ "Viewing huddlz as"

      Communities.change_member_role!(membership, :member, actor: owner)

      assert_revisits(view, path)
    end

    test "the borrowed page is left alone by the admin's own groups", %{conn: conn} do
      admin = generate(user(role: :admin))
      owner = generate(user())
      person = generate(user())
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      membership = generate(group_member(group_id: group.id, user_id: admin.id, actor: owner))

      conn = conn |> login(admin) |> post(~p"/admin/impersonations/#{person.id}")
      {:ok, view, _html} = conn |> recycle() |> live("/profile")

      Communities.remove_member!(membership, group.id, admin.id, actor: owner)

      assert render(view) =~ "Viewing huddlz as"
      refute_redirected(view)
    end
  end
end
