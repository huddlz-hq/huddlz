defmodule HuddlzWeb.HiddenGroupReadersTest do
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Communities
  alias HuddlzWeb.McpCase

  setup %{conn: conn} do
    owner = generate(user())
    reader = generate(user())
    group = generate(group(is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, actor: owner, title: "Book swap"))
    Communities.rsvp_huddl!(huddl, actor: reader)
    cancelled = Communities.cancel_huddl!(huddl, nil, actor: owner)
    %{conn: login(conn, reader), reader: reader, owner: owner, group: group, huddl: cancelled}
  end

  for mode <- [:week, :month] do
    test "the #{mode} calendar shows the scheduled cancellation without a private destination",
         ctx do
      hide_group(ctx)
      date = HuddlzWeb.HuddlSchedule.local_starts_at(ctx.huddl)
      path = calendar_path(unquote(mode), date)
      {:ok, view, html} = live(ctx.conn, path)

      assert has_element?(view, "#calendar-entry-#{ctx.huddl.id}", ctx.huddl.title)
      assert has_element?(view, "#calendar-entry-#{ctx.huddl.id}", "Cancelled")

      assert has_element?(
               view,
               "#calendar-entry-#{ctx.huddl.id} time",
               HuddlzWeb.HuddlSchedule.start_time(ctx.huddl)
             )

      refute has_element?(view, "a[href]", ctx.huddl.title)
      refute html =~ ctx.group.slug
      refute html =~ to_string(ctx.group.name)
    end
  end

  test "personal discovery excludes the cancelled date", ctx do
    hide_group(ctx)
    {:ok, view, _} = live(ctx.conn, "/discover?yours=attending")
    assert has_element?(view, "main", "Nothing you're attending")
    refute render(view) =~ ctx.huddl.title
  end

  test "the edit route returns the reader to their agenda when the host is hidden", ctx do
    hide_group(ctx)
    group_path = "/groups/#{ctx.group.slug}"

    assert {:error,
            {:redirect,
             %{to: "/agenda", flash: %{"error" => "This huddl is no longer available."}}}} =
             live(ctx.conn, "#{group_path}/huddlz/#{ctx.huddl.id}/edit")
  end

  test "a detail page refreshed after its host becomes private returns to the agenda", ctx do
    {:ok, view, _} = live(ctx.conn, "/groups/#{ctx.group.slug}/huddlz/#{ctx.huddl.id}")
    hide_group(ctx)
    send(view.pid, {:huddl_changed, ctx.huddl.id})
    assert_redirect(view, "/agenda", 5_000)
  end

  test "MCP detail and attendance search return only the scheduled cancellation", ctx do
    hide_group(ctx)
    agent = McpCase.connect(ctx.reader)
    detail = McpCase.call(agent, "get_huddl", %{huddl_id: ctx.huddl.id})
    search = McpCase.call(agent, "search_huddlz", %{relationship: "attending", anywhere: true})

    assert [entry] = search["items"]

    for result <- [detail, entry] do
      assert result["id"] == ctx.huddl.id
      assert result["title"] == ctx.huddl.title
      assert result["starts_at"] == DateTime.to_iso8601(ctx.huddl.starts_at)
      assert result["status"] == "cancelled"

      for field <- ~w(group_id group_slug url description physical_location virtual_link) do
        assert is_nil(result[field])
      end
    end
  end

  defp hide_group(ctx) do
    ctx.group
    |> Ash.Changeset.for_update(:update_details, %{is_public: false}, actor: ctx.owner)
    |> Ash.update!()
  end

  defp calendar_path(:week, date), do: "/calendar/week?week=#{DateTime.to_date(date)}"

  defp calendar_path(:month, date),
    do: "/calendar/month?month=#{Calendar.strftime(date, "%Y-%m")}"
end
