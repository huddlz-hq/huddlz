defmodule HuddlzWeb.HuddlLive.UpdatesSettingsTest do
  # Each of these changes a setting for the whole server, so nothing can run beside it.
  use HuddlzWeb.ConnCase, async: false

  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Communities

  setup %{conn: conn} do
    owner = agreed(generate(user()))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    check_says("fine")
    page = "/groups/#{group.slug}/huddlz/#{huddl.id}"
    %{conn: login(conn, owner), owner: owner, huddl: huddl, page: page}
  end

  test "nobody is invited to write what can't be checked", ctx do
    kept = Application.get_env(:huddlz, :anthropic)
    Application.put_env(:huddlz, :anthropic, api_key: nil)
    on_exit(fn -> Application.put_env(:huddlz, :anthropic, kept) end)

    ctx.conn |> visit(ctx.page) |> refute_has("textarea") |> refute_has("button", text: "Send")

    assert {:error, _not_sent} = write(ctx)
    refute_received :words_read
  end

  test "someone who writes a great deal in an hour is asked to wait", ctx do
    Huddlz.RateLimitTestHelper.enable_rate_limiting()
    session = visit(ctx.conn, ctx.page)

    for _ <- 1..30 do
      assert {:ok, _update} = write(ctx)
      assert_received :words_read
    end

    session
    |> fill_in("Your update", with: "See you there")
    |> click_button("#send-update", "")
    |> unwrap(&Phoenix.LiveViewTest.render_async/1)
    |> assert_has("[role=alert]", text: "You've written a lot in the past hour. Try again later.")

    refute_received :words_read
  end

  defp write(ctx),
    do: Communities.send_huddl_update(ctx.huddl.id, "See you there", actor: ctx.owner)
end
