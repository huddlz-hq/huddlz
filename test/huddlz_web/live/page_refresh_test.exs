defmodule HuddlzWeb.PageRefreshTest do
  use HuddlzWeb.ConnCase, async: true
  use Mimic

  import Phoenix.LiveViewTest

  alias AshPostgres.DataLayer
  alias Huddlz.Communities
  alias Huddlz.Communities.{GroupInvitation, GroupLocation, Huddl}

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: true))
    %{conn: login(build_conn(), owner), group: group, owner: owner}
  end

  test "a huddl stays open when its attendance cannot refresh", ctx do
    huddl = generate(huddl(group_id: ctx.group.id, actor: ctx.owner))
    {:ok, view, _} = live(ctx.conn, "/groups/#{ctx.group.slug}/huddlz/#{huddl.id}")
    assert_stays_open(view, {:huddl_changed, huddl.id}, huddl.title)
  end

  test "a group stays open when its membership cannot refresh", ctx do
    {:ok, view, _} = live(ctx.conn, "/groups/#{ctx.group.slug}")
    assert_stays_open(view, {:group_membership_changed, ctx.group.id}, ctx.group.name)
  end

  test "Discover keeps its list when it cannot search again", ctx do
    huddl = generate(huddl(group_id: ctx.group.id, actor: ctx.owner))
    {:ok, view, _} = live(ctx.conn, "/discover")

    fail_reads(view, Huddl)
    send(view.pid, {:huddl_changed, huddl.id})
    assert has_element?(view, ".card-title", huddl.title)
  end

  for section <- ["members", "social"] do
    test "the organizer #{section} page stays open when its group cannot refresh", ctx do
      {:ok, view, _} = live(ctx.conn, "/organize/#{ctx.group.slug}/#{unquote(section)}")
      assert_stays_open(view, {:group_membership_changed, ctx.group.id}, ctx.group.name)
    end
  end

  test "a private group stops showing its page to a visitor", ctx do
    {:ok, view, _} = live(build_conn(), "/groups/#{ctx.group.slug}")
    Ash.Seed.update!(ctx.group, %{is_public: false})
    send(view.pid, {:group_membership_changed, ctx.group.id})
    assert_redirect(view, "/discover?scope=groups")
  end

  # The open page visits itself again, as a page does when access changes,
  # and the visitor sees what a fresh visit shows: the huddl isn't there.
  test "a private huddl closes for a visitor as a fresh visit would", ctx do
    huddl = generate(huddl(group_id: ctx.group.id, actor: ctx.owner, is_private: false))
    path = "/groups/#{ctx.group.slug}/huddlz/#{huddl.id}"
    {:ok, view, _} = live(build_conn(), path)
    Ash.Seed.update!(huddl, %{is_private: true})
    send(view.pid, {:huddl_changed, huddl.id})
    assert_redirect(view, path, 1_000)
    assert_raise HuddlzWeb.NotFoundError, fn -> live(build_conn(), path) end
  end

  test "an invitation stays open when its current status cannot be checked", ctx do
    invitee = generate(user())
    group = generate(group(actor: ctx.owner, is_public: false))
    invitation = Communities.invite_to_group!(group.id, invitee.id, :member, actor: ctx.owner)
    {:ok, view, _} = build_conn() |> login(invitee) |> live("/invitations/#{invitation.id}")
    # The click lands before the page hears of it.
    Ash.Seed.update!(invitation, %{status: :revoked})

    fail_reads(view, GroupInvitation)
    view |> element("#accept-invitation") |> render_click()
    assert has_element?(view, "#flash-error", "Couldn't refresh this invitation.")
    refute_redirected(view)
  end

  test "a saved location remains visible when checking it for deletion fails", ctx do
    location =
      generate(group_location(group_id: ctx.group.id, name: "Clubhouse", actor: ctx.owner))

    {:ok, view, _} = live(ctx.conn, "/groups/#{ctx.group.slug}/locations")

    fail_reads(view, GroupLocation)
    html = view |> element("#open-delete-location-#{location.id}") |> render_click()
    assert html =~ "We couldn&#39;t check if that location is in use. Please try again."
    assert html =~ "Clubhouse"
  end

  defp fail_reads(view, resource) do
    DataLayer
    |> stub(:run_query, fn
      _query, ^resource ->
        {:error, DBConnection.ConnectionError.exception("connection unavailable")}

      query, other ->
        Mimic.call_original(DataLayer, :run_query, [query, other])
    end)
    |> allow(self(), view.pid)
  end

  defp assert_stays_open(view, message, title) do
    DataLayer
    |> expect(:run_query, fn _query, _resource ->
      {:error, DBConnection.ConnectionError.exception("connection temporarily unavailable")}
    end)
    |> allow(self(), view.pid)

    send(view.pid, message)
    assert view |> render() |> Floki.parse_fragment!() |> Floki.text() =~ to_string(title)
    refute_redirected(view)
  end
end
