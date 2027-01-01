defmodule UnavailableNotificationTargetSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import PhoenixTest

  alias Huddlz.Communities
  alias Huddlz.Notifications

  step "I have a notification for a deleted huddl named {string}",
       %{args: [title], current_user: user} = context do
    group =
      generate(
        group(
          owner_id: user.id,
          actor: user,
          is_public: true
        )
      )

    huddl =
      generate(
        huddl(
          creator_id: user.id,
          actor: user,
          group_id: group.id,
          title: title
        )
      )

    {:ok, _job} =
      Notifications.deliver(user, :waitlist_promoted, %{
        "huddl_id" => huddl.id,
        "huddl_title" => huddl.title,
        "group_slug" => group.slug,
        "starts_at_iso" => DateTime.to_iso8601(huddl.starts_at)
      })

    # Simulate a target removed outside normal lifecycle policy. Published
    # huddlz cannot be hard-deleted through the application.
    :ok = Communities.destroy_huddl(huddl, authorize?: false)

    context
  end

  step "I open the notification {string}", %{args: [title]} = context do
    session = click_link(context[:session] || context[:conn], "Open #{title}")
    Map.merge(context, %{session: session, conn: session})
  end
end
