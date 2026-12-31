defmodule FormerMemberSpotsSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.{Huddl, HuddlAttendee}
  alias Huddlz.Notifications

  step "the owner cancels {string}", %{args: [title]} = context do
    huddl = find_huddl(title)
    Communities.cancel_huddl!(huddl, "The venue is closed", actor: huddl.group.owner)
    context
  end

  step "{string} is told that {string} was cancelled", %{args: [email, title]} = context do
    assert [_notice] = cancellation_notices(email, title)
    context
  end

  step "{string} is not told that {string} was cancelled", %{args: [email, title]} = context do
    assert [] = cancellation_notices(email, title)
    context
  end

  step "{string} is told they were removed from {string} and lost their RSVPs",
       %{args: [email, group]} = context do
    lost = "lost access to its members-only huddlz, and any RSVPs you had to upcoming ones."
    user = Accounts.get_by_email!(email, authorize?: false)

    Oban.drain_queue(queue: :notifications)
    subject = "You were removed from #{group}"
    assert_received {:email, %{subject: ^subject, text_body: body}}
    assert body =~ lost

    assert %{results: [notification]} =
             Notifications.list_for_user!(actor: user, page: [limit: 1])

    assert notification.title == "Removed from #{group}"
    assert notification.description =~ lost
    context
  end

  step "{string} still has their RSVP to {string}", %{args: [email, title]} = context do
    user = Accounts.get_by_email!(email, authorize?: false)

    assert HuddlAttendee
           |> Ash.Query.filter(user_id == ^user.id and huddl_id == ^find_huddl(title).id)
           |> Ash.exists?(authorize?: false)

    context
  end

  step "I have the page for {string} open", %{args: [title]} = context do
    huddl = find_huddl(title)

    session =
      visit(context[:session] || context[:conn], "/groups/#{huddl.group.slug}/huddlz/#{huddl.id}")

    Map.merge(context, %{session: session, conn: session})
  end

  step "the page I left open shows that I am going", context do
    context.session
    |> assert_has("button", text: "Cancel RSVP")
    |> refute_has("button", text: "Leave waitlist")

    context
  end

  step "the page I left open does not name {string} among the people going",
       %{args: [name]} = context do
    refute_has(context.session, "*", text: name)
    context
  end

  step "the page I left open shows the same unavailable page as a fresh visit", context do
    session = context.session
    {path, _flash} = Phoenix.LiveViewTest.assert_redirect(session.view, 5_000)
    assert path == session.current_path

    # The agenda opened at sign-in visits itself again too, and what it sends
    # here could be taken for the response. A process of its own hears only that.
    fresh_visit =
      Task.async(fn ->
        Phoenix.ConnTest.assert_error_sent(404, fn ->
          Phoenix.ConnTest.dispatch(session.conn, HuddlzWeb.Endpoint, :get, path)
        end)
      end)

    {404, _headers, body} = Task.await(fresh_visit)

    assert body =~ "This path doesn’t lead to a huddl."

    context
  end

  defp cancellation_notices(email, title) do
    user = Accounts.get_by_email!(email, authorize?: false)

    [actor: user, page: false]
    |> Notifications.list_for_user!()
    |> Enum.filter(&(&1.trigger == "huddl_cancelled" and &1.payload["huddl_title"] == title))
  end

  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.Query.load(group: :owner)
    |> Ash.read_one!(authorize?: false)
  end
end
