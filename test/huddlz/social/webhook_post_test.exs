defmodule Huddlz.Social.WebhookPostTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities.SocialPost
  alias Huddlz.Social
  alias Huddlz.Social.Discord

  test "Slack posts literal huddl details and a clickable huddl link" do
    {payload, link} =
      publish_to(
        [kind: :slack, webhook_url: "https://hooks.slack.com/services/T000/B000/test"],
        "R&D <!channel> <!here> <!everyone>",
        "<@U123ABC> <https://example.org|venue>"
      )

    assert %{"text" => text} = payload
    assert text =~ "R&amp;D &lt;!channel&gt; &lt;!here&gt; &lt;!everyone&gt;"
    assert text =~ "&lt;@U123ABC&gt; &lt;https://example.org|venue&gt;"
    assert text =~ "*This week* &amp; more"
    assert payload["mrkdwn"] == false
    assert String.ends_with?(text, "\n" <> link)
  end

  test "Discord posts literal huddl details and a clickable huddl link without pinging anyone" do
    {payload, link} =
      publish_to(
        [kind: :discord, webhook_url: "https://discord.com/api/webhooks/123/test"],
        "@everyone @here <@123> <@&456>",
        ~S|[Venue](https://example.org) \[Annex](https://example.org)|
      )

    assert payload["allowed_mentions"] == %{"parse" => []}
    text = Map.fetch!(payload, "content")
    assert text =~ ~S|@everyone @here \<@123\> \<@&456\>|
    assert text =~ ~S|\[Venue\](https://example.org) \\\[Annex\](https://example.org)|
    assert text =~ ~S|\*This week\* & more|
    assert String.ends_with?(text, "\n" <> link)
  end

  # The slug rule refuses an underscore, but a group written by the previous
  # release can carry one until the slug repair reaches it.
  test "Discord receives the huddl link exactly as it is, whatever the group's address" do
    {payload, link} =
      publish_to(
        [kind: :discord, webhook_url: "https://discord.com/api/webhooks/123/test"],
        "Book night",
        "12 Main St",
        legacy_slug: "book_club"
      )

    assert link =~ "/groups/book_club/"
    assert String.ends_with?(payload["content"], "\n" <> link)
  end

  test "a Discord post stays within the platform's limit and keeps its whole link" do
    test = self()

    Req.Test.stub(Social, fn conn ->
      send(test, {:posted, conn.body_params})
      Req.Test.json(conn, %{})
    end)

    link = "https://huddlz.example/groups/book_club/huddlz/3f6c0a52-9a0e-4d0e-a1a9-0f2f8f4f6e11"
    body = String.duplicate("*_~ ", 400)

    assert :ok =
             Discord.post(
               "https://discord.com/api/webhooks/123/test",
               body,
               link,
               plug: {Req.Test, Social}
             )

    assert_received {:posted, %{"content" => content}}
    assert String.length(content) <= 2000
    assert String.ends_with?(content, "…\n" <> link)
    # Nothing is cut in the middle of an escape.
    refute content =~ "\\…"
  end

  test "a link too long for Discord to carry is left out, and the words still arrive" do
    test = self()

    Req.Test.stub(Social, fn conn ->
      send(test, {:posted, conn.body_params})
      Req.Test.json(conn, %{})
    end)

    link = "https://huddlz.example/groups/" <> String.duplicate("a", 2000) <> "/huddlz/1"

    assert :ok =
             Discord.post(
               "https://discord.com/api/webhooks/123/test",
               "Book night\nToday at 6:00 PM",
               link,
               plug: {Req.Test, Social}
             )

    assert_received {:posted, %{"content" => "Book night\nToday at 6:00 PM"}}
  end

  defp publish_to(place, title, address, extra \\ []) do
    test = self()

    Req.Test.stub(Social, fn conn ->
      send(test, {:posted, conn.body_params})
      Req.Test.json(conn, %{})
    end)

    owner = generate(user(role: :user))
    slug = Keyword.get_lazy(extra, :slug, fn -> "club-#{System.unique_integer([:positive])}" end)
    group = generate(group(actor: owner, is_public: true, slug: slug)) |> with_legacy_slug(extra)
    opts = [group_id: group.id, actor: owner]
    opening_line = Keyword.get(extra, :opening_line, "*This week* & more")

    generate(
      social_connection(opts ++ place ++ [moments: [:when_published], opening_line: opening_line])
    )

    location = generate(group_location([address: address] ++ opts))
    huddl = generate(huddl([title: title, group_location_id: location.id] ++ opts))
    AshOban.Test.schedule_and_run_triggers(SocialPost, drain_queues?: true)

    assert_received {:posted, payload}
    {payload, Social.huddl_link(%{huddl | group: group})}
  end

  defp with_legacy_slug(group, extra) do
    case Keyword.fetch(extra, :legacy_slug) do
      {:ok, slug} ->
        Huddlz.Repo.query!("UPDATE groups SET slug = $1 WHERE id = $2", [
          slug,
          Ecto.UUID.dump!(group.id)
        ])

        %{group | slug: slug}

      :error ->
        group
    end
  end
end
