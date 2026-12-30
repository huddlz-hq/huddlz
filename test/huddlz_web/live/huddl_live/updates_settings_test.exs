defmodule HuddlzWeb.HuddlLive.UpdatesSettingsTest do
  # Each of these changes a setting for the whole server, so nothing can run beside it.
  use HuddlzWeb.ConnCase, async: false

  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Communities
  alias Huddlz.RulesCheck.NotSent

  setup %{conn: conn} do
    owner = agreed(generate(user()))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    check_says("fine")
    page = "/groups/#{group.slug}/huddlz/#{huddl.id}"
    %{conn: login(conn, owner), owner: owner, huddl: huddl, page: page}
  end

  test "nobody is invited to write what can't be checked", ctx do
    put_setting(:anthropic, api_key: nil)

    ctx.conn |> visit(ctx.page) |> refute_has("textarea") |> refute_has("button", text: "Send")

    assert %NotSent{reason: :unavailable} = not_sent(write(ctx))
    refute_received :words_read
  end

  test "words that break a rule can't be sent once the check may stop them", ctx do
    put_setting(:rules_check_blocks, true)
    check_says("breaks", "harassment", "you clown")

    ctx.conn
    |> visit(ctx.page)
    |> fill_in("Your update", with: "Theo, you clown")
    |> click_button("Post update")
    |> unwrap(&Phoenix.LiveViewTest.render_async(&1, 5_000))
    |> assert_has("[role=alert]", text: "“you clown” looks like harassment")
    |> refute_has("button", text: "Send it as it is")

    assert %NotSent{reason: :blocked} = not_sent(write(ctx, %{send_as_is: true}))
  end

  test "someone who writes a great deal in an hour is asked to wait", ctx do
    Huddlz.RateLimitTestHelper.enable_rate_limiting()
    for _ <- 1..30, do: assert({:ok, _update} = write(ctx))

    assert %NotSent{reason: :too_many} = error = not_sent(write(ctx))
    assert NotSent.explain(error) =~ ~r/^You've written a lot .* Try again in \d+ minutes\.$/
  end

  defp write(ctx, opts \\ %{}),
    do: Communities.send_huddl_update(ctx.huddl.id, "Theo, you clown", opts, actor: ctx.owner)

  defp not_sent({:error, %{errors: errors}}), do: Enum.find(errors, &is_struct(&1, NotSent))

  defp put_setting(key, value) do
    kept = Application.get_env(:huddlz, key)
    Application.put_env(:huddlz, key, value)
    on_exit(fn -> Application.put_env(:huddlz, key, kept) end)
  end
end
