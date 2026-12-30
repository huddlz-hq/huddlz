defmodule HuddlzWeb.Api.Json.HuddlUpdateTest do
  use HuddlzWeb.ApiCase, async: true

  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Communities

  @json "application/vnd.api+json"

  setup do
    owner = generate(user(display_name: "Olive Owner"))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    %{owner: owner, huddl: huddl}
  end

  test "organizers send, people going read, and an organizer removes", ctx do
    agreed(ctx.owner)
    check_says("fine")

    assert %{"data" => %{"id" => id}} = ctx |> send_update() |> json_response(201)

    going = generate(user())
    Communities.rsvp_huddl!(ctx.huddl, actor: going)

    assert [%{"body" => "See you there", "author_name" => "Olive Owner"}] = read(ctx, going)
    assert read(ctx, generate(user())) == []

    assert ctx.conn
           |> authenticated_conn(ctx.owner)
           |> delete("/api/json/huddl_updates/#{id}")
           |> Map.fetch!(:status) == 200

    assert read(ctx, going) == []
  end

  test "it says why an update wasn't sent", ctx do
    assert %{"code" => "agreement_required"} = refused(send_update(ctx))

    agreed(ctx.owner)
    check_says("unsure", "a threat", "See you")

    assert %{
             "code" => "confirmation_required",
             "detail" => "“See you” could read as a threat." <> _,
             "meta" => %{"rule" => "a threat", "quote" => "See you"}
           } = refused(send_update(ctx))

    assert ctx |> send_update(%{send_as_is: true}) |> json_response(201)

    check_says("breaks", "harassment", "See you")

    assert %{"code" => "breaks_rules", "detail" => "“See you” looks like harassment." <> _} =
             refused(send_update(ctx, %{send_as_is: true}))

    check_says("danger", "a threat", "See you")
    assert %{"code" => "held_for_staff"} = refused(send_update(ctx, %{send_as_is: true}))

    # Other words, because those are held now.
    check_unreachable()
    other_words = %{body: "The side door is open"}
    assert %{"code" => "check_unavailable"} = refused(send_update(ctx, other_words))
  end

  test "it refuses the same words while they're still being read", ctx do
    agreed(ctx.owner)

    again =
      once(fn ->
        assert %{"errors" => [%{"code" => "check_in_progress"}]} =
                 ctx |> send_update() |> json_response(409)
      end)

    check_says("fine", nil, nil, again)

    assert ctx |> send_update() |> json_response(201)
  end

  defp send_update(ctx, more \\ %{}) do
    attributes = Map.merge(%{huddl_id: ctx.huddl.id, body: "See you there"}, more)

    ctx.conn
    |> authenticated_conn(ctx.owner)
    |> put_req_header("content-type", @json)
    |> post("/api/json/huddl_updates", %{data: %{type: "huddl_update", attributes: attributes}})
  end

  defp refused(conn) do
    assert %{"errors" => [error]} = json_response(conn, 422)
    error
  end

  defp read(ctx, person) do
    ctx.conn
    |> authenticated_conn(person)
    |> get("/api/json/huddl_updates/by_huddl?huddl_id=#{ctx.huddl.id}")
    |> json_response(200)
    |> Map.fetch!("data")
    |> Enum.map(& &1["attributes"])
  end
end
