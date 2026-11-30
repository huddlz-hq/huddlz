defmodule Huddlz.Social.WebhookPostTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities.SocialPost
  alias Huddlz.Social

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

  defp publish_to(place, title, address) do
    test = self()

    Req.Test.stub(Social, fn conn ->
      send(test, {:posted, conn.body_params})
      Req.Test.json(conn, %{})
    end)

    owner = generate(user(role: :user))
    group = generate(group(actor: owner, is_public: true))
    opts = [group_id: group.id, actor: owner]

    generate(
      social_connection(
        opts ++ place ++ [moments: [:when_published], opening_line: "*This week* & more"]
      )
    )

    location = generate(group_location([address: address] ++ opts))
    huddl = generate(huddl([title: title, group_location_id: location.id] ++ opts))
    AshOban.Test.schedule_and_run_triggers(SocialPost, drain_queues?: true)

    assert_received {:posted, payload}
    {payload, Social.huddl_link(%{huddl | group: group})}
  end
end
