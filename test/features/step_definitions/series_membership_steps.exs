defmodule SeriesMembershipSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import HuddlzWeb.ApiCase
  import Phoenix.ConnTest

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Notifications

  step "a group has a weekly series that people are going to", context do
    owner = generate(user())
    group = generate(group(actor: owner, owner_id: owner.id, is_public: true))
    today = eastern_today()

    first =
      generate(
        huddl(
          title: "Thursday pairing",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/pairing",
          date: Date.add(today, 7),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(today, 28)
        )
      )

    Oban.drain_queue(queue: :default)

    series = [first | RecurrenceHelper.future_instances(first)]
    assert length(series) == 4

    attendee = generate(user())
    Enum.each(series, &Communities.rsvp_huddl!(&1, actor: attendee))
    Oban.drain_queue(queue: :notifications)
    flush_emails()

    Map.merge(context, %{
      series_owner: owner,
      series_attendee: attendee,
      series_template_id: first.huddl_template_id,
      series_before: series_snapshot(first.huddl_template_id)
    })
  end

  step "the owner makes the whole series members only through {string}",
       %{args: [api]} = context do
    [first | _] = dates = context.series_before.huddlz
    repeat_until = dates |> List.last() |> Map.fetch!(:starts_at) |> DateTime.to_date()

    context.conn
    |> authenticated_conn(context.series_owner)
    |> update(api, first.id, %{
      "edit_type" => "all",
      "frequency" => "weekly",
      "repeat_until" => Date.to_iso8601(repeat_until),
      "is_private" => true
    })
    |> json_response(200)

    context
  end

  step "the original dates are members only and the drop-in has no spots on them", context do
    for date <- context.series_before.huddlz do
      huddl = Ash.get!(Huddl, date.id, actor: context.series_owner)
      assert huddl.is_private and is_nil(huddl.cancelled_at)
      assert huddl.starts_at == date.starts_at
      assert [] == Communities.check_user_rsvp!(huddl.id, actor: context.series_attendee)
    end

    context
  end

  step "the owner makes the series' group private through {string}", %{args: [api]} = context do
    [first | _] = context.series_before.huddlz
    id = first.group_id
    conn = authenticated_conn(context.conn, context.series_owner)

    case api do
      "JSON:API" ->
        response =
          conn
          |> json_api_headers()
          |> dispatch(HuddlzWeb.Endpoint, :patch, "/api/json/groups/#{id}", %{
            "data" => %{"type" => "group", "id" => id, "attributes" => %{"is_public" => false}}
          })

        assert %{"data" => %{"attributes" => %{"is_public" => false}}} =
                 json_response(response, 200)

      "GraphQL" ->
        response =
          gql_post(conn, """
          mutation {
            updateGroup(id: "#{id}", input: {isPublic: false}) {
              result { isPublic }
              errors { message }
            }
          }
          """)

        assert %{
                 "data" => %{
                   "updateGroup" => %{"result" => %{"isPublic" => false}, "errors" => []}
                 }
               } =
                 json_response(response, 200)
    end

    context
  end

  step "the drop-in has no spots on any of the original dates", context do
    for date <- context.series_before.huddlz do
      assert [] == Communities.check_user_rsvp!(date.id, actor: context.series_attendee)
      assert Ash.get!(Huddl, date.id, actor: context.series_owner).starts_at == date.starts_at
    end

    context
  end

  step "the drop-in is told once that their spots were released", context do
    Oban.drain_queue(queue: :notifications)
    address = to_string(context.series_attendee.email)

    assert ["Your spot was released: Thursday pairing"] ==
             for(%{to: [{_, ^address}], subject: subject} <- flush_emails(), do: subject)

    assert ["Your spot was released: Thursday pairing"] ==
             for(
               %{trigger: "spot_released", title: title} <-
                 Notifications.list_for_user!(actor: context.series_attendee, page: false),
               do: title
             )

    context
  end

  step "I organize a different group with a huddl of my own", context do
    me = generate(user())
    my_group = generate(group(actor: me, owner_id: me.id, is_public: true))

    my_huddl =
      generate(
        huddl(
          title: "Lunchtime check-in",
          group_id: my_group.id,
          actor: me,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/lunch",
          date: Date.add(eastern_today(), 2)
        )
      )

    Map.merge(context, %{
      me: me,
      my_group: my_group,
      my_huddl: my_huddl,
      conn: authenticated_conn(context.conn, me)
    })
  end

  step "I edit my huddl and its whole series through {string}, naming the other group's series",
       %{args: [api]} = context do
    update(context.conn, api, context.my_huddl.id, %{
      "title" => "Renamed by another group",
      "huddl_template_id" => context.series_template_id,
      "edit_type" => "all",
      "frequency" => "weekly",
      "repeat_until" => Date.to_iso8601(Date.add(eastern_today(), 2))
    })

    context
  end

  step "I schedule a huddl through {string}, naming the other group's series",
       %{args: [api]} = context do
    starts_at = DateTime.utc_now() |> DateTime.add(3, :day) |> DateTime.truncate(:second)

    create(context.conn, api, %{
      "title" => "Another lunchtime check-in",
      "group_id" => context.my_group.id,
      "event_type" => "virtual",
      "virtual_link" => "https://meet.example.com/lunch",
      "starts_at" => DateTime.to_iso8601(starts_at),
      "ends_at" => DateTime.to_iso8601(DateTime.add(starts_at, 1, :hour)),
      "huddl_template_id" => context.series_template_id
    })

    context
  end

  step "the other group's series is exactly as it was", context do
    assert series_snapshot(context.series_template_id) == context.series_before
    context
  end

  step "nobody going to the other group's series is told it changed", context do
    Oban.drain_queue(queue: :notifications)
    assert flush_emails() == []
    context
  end

  step "none of my group's huddlz is part of the other group's series", context do
    mine =
      Huddl
      |> Ash.Query.filter(group_id == ^context.my_group.id)
      |> Ash.read!(actor: context.me)

    assert mine != []
    refute Enum.any?(mine, &(&1.huddl_template_id == context.series_template_id))
    context
  end

  step "an attendee is going to my {string} one-off", %{args: [kind]} = context do
    if kind == "detached" do
      Ash.Seed.update!(context.my_huddl, %{huddl_template_id: context.series_template_id})
    end

    attendee = generate(user())
    Communities.rsvp_huddl!(context.my_huddl, actor: attendee)
    Oban.drain_queue(queue: :notifications)
    flush_emails()
    Map.put(context, :attendee, attendee)
  end

  step "I rename my huddl through the API requesting the whole series {string}",
       %{args: [schedule]} = context do
    attrs = %{"edit_type" => "all", "title" => "Lunch on Friday"}

    attrs =
      if schedule == "with a schedule" do
        Map.merge(attrs, %{
          "frequency" => "weekly",
          "repeat_until" => Date.to_iso8601(Date.add(eastern_today(), 14))
        })
      else
        attrs
      end

    assert %{"data" => %{"attributes" => %{"title" => "Lunch on Friday"}}} =
             context.conn |> update("JSON:API", context.my_huddl.id, attrs) |> json_response(200)

    context
  end

  step "its attendee receives exactly one ordinary update for the renamed huddl", context do
    Oban.drain_queue(queue: :notifications)
    assert [email] = flush_emails()
    assert email.subject == "Updated: Lunch on Friday"
    assert email.to == [{"", to_string(context.attendee.email)}]
    context
  end

  # The series as the people going to it see it: its schedule, and each of
  # its huddlz with its title, times and whether it is still on.
  defp series_snapshot(template_id) do
    template = Ash.get!(HuddlTemplate, template_id, authorize?: false)

    huddlz =
      Huddl
      |> Ash.Query.filter(huddl_template_id == ^template_id and group_id == ^template.group_id)
      |> Ash.Query.sort(starts_at: :asc)
      |> Ash.read!(authorize?: false)
      |> Enum.map(&Map.take(&1, [:id, :group_id, :title, :starts_at, :ends_at, :cancelled_at]))

    %{
      schedule:
        Map.take(template, [:repeat_until, :interval, :unit, :starts_at_local, :ends_at_local]),
      huddlz: huddlz
    }
  end

  defp update(conn, "JSON:API", id, attributes) do
    conn
    |> json_api_headers()
    |> dispatch(HuddlzWeb.Endpoint, :patch, "/api/json/huddlz/#{id}", %{
      "data" => %{"type" => "huddl", "id" => id, "attributes" => attributes}
    })
  end

  defp update(conn, "GraphQL", id, attributes) do
    gql_post(
      conn,
      """
      mutation EditHuddl($id: ID!, $input: UpdateHuddlInput!) {
        updateHuddl(id: $id, input: $input) {
          result { id }
          errors { message fields }
        }
      }
      """,
      %{"id" => id, "input" => camelize_keys(attributes)}
    )
  end

  defp create(conn, "JSON:API", attributes) do
    conn
    |> json_api_headers()
    |> dispatch(HuddlzWeb.Endpoint, :post, "/api/json/huddlz", %{
      "data" => %{"type" => "huddl", "attributes" => attributes}
    })
  end

  defp create(conn, "GraphQL", attributes) do
    gql_post(
      conn,
      """
      mutation ScheduleHuddl($input: CreateHuddlInput!) {
        createHuddl(input: $input) {
          result { id }
          errors { message fields }
        }
      }
      """,
      %{"input" => camelize_keys(attributes)}
    )
  end

  defp json_api_headers(conn) do
    conn
    |> Plug.Conn.put_req_header("content-type", "application/vnd.api+json")
    |> Plug.Conn.put_req_header("accept", "application/vnd.api+json")
  end

  defp camelize_keys(attributes) do
    Map.new(attributes, fn {key, value} ->
      [first | rest] = String.split(key, "_")
      {Enum.join([first | Enum.map(rest, &String.capitalize/1)]), value}
    end)
  end

  defp flush_emails(acc \\ []) do
    receive do
      {:email, email} -> flush_emails([email | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
