defmodule WhosGoingSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import HuddlzWeb.ApiCase, only: [authenticated_conn: 2, gql_post: 3]
  import Phoenix.ConnTest, only: [build_conn: 0, dispatch: 4, json_response: 2]
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, Huddl, HuddlAttendee}

  step "an upcoming huddl {string} exists in {string}", %{args: [title, group_name]} = context do
    group = find_group(group_name)

    huddl =
      generate(
        huddl(
          title: title,
          group_id: group.id,
          creator_id: group.owner_id,
          is_private: false,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/#{System.unique_integer([:positive])}"
        )
      )

    Map.update(context, :huddls, [huddl], &[huddl | &1])
  end

  step "a past huddl {string} exists in {string}", %{args: [title, group_name]} = context do
    group = find_group(group_name)

    huddl =
      generate(
        past_huddl(
          title: title,
          group_id: group.id,
          creator_id: group.owner_id,
          is_private: false,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/#{System.unique_integer([:positive])}"
        )
      )

    Map.update(context, :huddls, [huddl], &[huddl | &1])
  end

  step "{string} and {string} have RSVPd to {string}",
       %{args: [first, second, title]} = context do
    huddl = find_huddl(title)
    Enum.each([first, second], &rsvp(find_user(&1), huddl))
    context
  end

  step "{int} more people have RSVPd to {string}", %{args: [count, title]} = context do
    huddl = find_huddl(title)
    for _ <- 1..count//1, do: rsvp(generate(user(role: :user)), huddl)
    context
  end

  step "{string} has room for {int} people", %{args: [title, room]} = context do
    huddl = find_huddl(title)

    Huddlz.Repo.query!("UPDATE huddlz SET max_attendees = $1 WHERE id = $2", [
      room,
      Ecto.UUID.dump!(huddl.id)
    ])

    context
  end

  step "{string} becomes members-only", %{args: [title]} = context do
    huddl = find_huddl(title)
    owner = Ash.get!(User, huddl.group.owner_id, authorize?: false)
    Communities.update_huddl!(huddl, %{is_private: true}, actor: owner)
    context
  end

  step "{string} RSVPs to {string} in another session", %{args: [email, title]} = context do
    Communities.rsvp_huddl!(find_huddl(title), actor: find_user(email))
    context
  end

  step "the people going are {string}", %{args: [names]} = context do
    expected = names |> String.split(",") |> Enum.map(&String.trim/1)

    session =
      Enum.reduce(expected, context.session, fn name, session ->
        assert_has(session, "#huddl-going li", text: name)
      end)

    assert_has(session, "#huddl-going li", count: length(expected))
    context
  end

  step "{int} people going are named", %{args: [count]} = context do
    assert_has(context.session, "#huddl-going li", count: count)
    context
  end

  step "nobody going is named", context do
    refute_has(context.session, "#huddl-going li")
    context
  end

  step "{string} reads who is going to {string} through {string}",
       %{args: [email, title, api]} = context do
    huddl = find_huddl(title)
    conn = authenticated_conn(build_conn(), find_user(email))

    names =
      case api do
        "GraphQL" ->
          body =
            conn
            |> gql_post("query { huddlAttendees(huddlId: \"#{huddl.id}\") { displayName } }", %{})
            |> json_response(200)

          refute Map.has_key?(body, "errors"), inspect(body)
          Enum.map(body["data"]["huddlAttendees"], & &1["displayName"])

        "JSON:API" ->
          conn
          |> dispatch(
            HuddlzWeb.Endpoint,
            :get,
            "/api/json/huddl_attendees/by_huddl?huddl_id=#{huddl.id}"
          )
          |> json_response(200)
          |> Map.fetch!("data")
          |> Enum.map(& &1["attributes"]["display_name"])
      end

    Map.put(context, :people_going, names)
  end

  step "the API names {string} among the people going", %{args: [name]} = context do
    assert name in context.people_going
    context
  end

  step "the API names nobody", context do
    assert context.people_going == []
    context
  end

  step "{string} is told someone RSVPd to {string}, now with {int} {word} going",
       %{args: [email, title, count, _people]} = context do
    assert_told(context, email, "Someone RSVPd to #{title}", "New RSVP: #{title}", count)
  end

  step "{string} is told someone cancelled their RSVP to {string}, now with {int} {word} going",
       %{args: [email, title, count, _people]} = context do
    assert_told(
      context,
      email,
      "Someone cancelled their RSVP to #{title}",
      "RSVP cancelled: #{title}",
      count
    )
  end

  step "{string} is told {string}", %{args: [email, news]} = context do
    context = deliver_queued(context)

    assert Enum.any?(context.sent, &(&1.subject == news and addressed_to?(&1, email)))
    context
  end

  step "nothing sent to {string} names {string}", %{args: [email, name]} = context do
    context = deliver_queued(context)

    refute context.sent
           |> Enum.filter(&addressed_to?(&1, email))
           |> Enum.any?(&(&1.subject <> &1.text_body <> &1.html_body =~ name))

    refute inspect(inbox(email)) =~ name
    context
  end

  step "the inbox of {string} names {string}", %{args: [email, name]} = context do
    assert inspect(inbox(email)) =~ name
    context
  end

  step "the inbox of {string} no longer names {string}", %{args: [email, name]} = context do
    refute inspect(inbox(email)) =~ name
    context
  end

  step "{string} is over", %{args: [title]} = context do
    ended_at = DateTime.add(DateTime.utc_now(), -1, :hour)

    title
    |> find_huddl()
    |> Ash.Seed.update!(%{starts_at: DateTime.add(ended_at, -2, :hour), ends_at: ended_at})

    context
  end

  defp assert_told(context, email, subject, inbox_title, count) do
    context = deliver_queued(context)
    people = if count == 1, do: "1 person is", else: "#{count} people are"

    assert [mail] =
             Enum.filter(context.sent, &(&1.subject == subject and addressed_to?(&1, email)))

    assert mail.text_body =~ "#{people} going now"
    assert Enum.any?(inbox(email), &(&1.title == inbox_title))
    context
  end

  # Delivers everything queued and keeps every email sent so far in the scenario.
  defp deliver_queued(context) do
    Oban.drain_queue(queue: :notifications)
    Map.put(context, :sent, Map.get(context, :sent, []) ++ mailbox())
  end

  defp mailbox do
    receive do
      {:email, mail} -> [mail | mailbox()]
    after
      0 -> []
    end
  end

  defp addressed_to?(mail, email), do: Enum.any?(mail.to, fn {_name, to} -> to == email end)

  defp inbox(email) do
    Huddlz.Notifications.list_for_user!(actor: find_user(email), page: [limit: 100]).results
  end

  defp rsvp(user, huddl) do
    HuddlAttendee
    |> Ash.Changeset.for_create(:rsvp, %{huddl_id: huddl.id, user_id: user.id})
    |> Ash.create!(authorize?: false)
  end

  defp find_group(name) do
    Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
  end

  defp find_user(email) do
    User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
  end

  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.Query.load(:group)
    |> Ash.read_one!(authorize?: false)
  end
end
