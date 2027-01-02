defmodule HuddlzByDaySteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import HuddlzWeb.ApiCase
  import Phoenix.ConnTest

  alias Huddlz.Communities.Huddl

  step "these huddlz are on, by the clock in New York:", context do
    group = generate(group(is_public: true))

    for row <- context.datatable.maps do
      generate(
        huddl_at_location(
          group_id: group.id,
          title: row["title"],
          starts_at: at(row["from"], "America/New_York"),
          ends_at: at(row["until"], "America/New_York")
        )
      )
    end

    context
  end

  # The clock of the search is a private argument, so these days stay put
  # whenever the tests run.
  step "someone in {string} looks for huddlz {string} at {string}",
       %{args: [zone, period, now]} = context do
    found =
      Huddl
      |> Ash.Query.new()
      |> Ash.Query.set_argument(:now, at(now, zone))
      |> Ash.Query.for_read(:search, %{date_filter: date_filter(period), search_time_zone: zone})
      |> Ash.read!(actor: nil)

    Map.put(context, :found, Enum.map(found, & &1.title))
  end

  step "they find {string}", %{args: [titles]} = context do
    assert Enum.sort(context.found) == titles |> String.split(", ", trim: true) |> Enum.sort()
    context
  end

  step "{string} started an hour ago and is on for {int} more days",
       %{args: [title, days]} = context do
    now = DateTime.utc_now()

    generate(
      huddl_at_location(
        title: title,
        starts_at: DateTime.add(now, -1, :hour),
        ends_at: DateTime.add(now, days, :day)
      )
    )

    context
  end

  step "{string} starts {int} days from now", %{args: [title, days]} = context do
    starts_at = DateTime.add(DateTime.utc_now(), days, :day)
    ends_at = DateTime.add(starts_at, 1, :hour)
    generate(huddl_at_location(title: title, starts_at: starts_at, ends_at: ends_at))
    context
  end

  step "a client asks {string} for huddlz {string} in {string}",
       %{args: [api, period, zone]} = context do
    zone = if zone != "", do: zone
    Map.merge(context, ask(api, context.conn, date_filter(period), zone))
  end

  step "the client is told the search needs a time zone", context do
    assert [%{"code" => "invalid_argument"} = error] = context.errors
    assert (error["detail"] || error["message"]) =~ "search time zone must be resolved"
    context
  end

  defp ask("JSON:API", conn, date_filter, zone) do
    params = %{"date_filter" => date_filter, "fields" => %{"huddl" => "title"}}
    params = if zone, do: Map.put(params, "search_time_zone", zone), else: params
    conn = dispatch(conn, HuddlzWeb.Endpoint, :get, "/api/json/huddlz", params)
    response = json_response(conn, if(conn.status == 200, do: 200, else: 400))

    %{
      found: Enum.map(response["data"] || [], & &1["attributes"]["title"]),
      errors: response["errors"]
    }
  end

  defp ask("GraphQL", conn, date_filter, zone) do
    query = """
    query ($when: String, $zone: String) {
      searchHuddlz(dateFilter: $when, searchTimeZone: $zone) { results { title } }
    }
    """

    response =
      conn |> gql_post(query, %{when: date_filter, zone: zone}) |> json_response(200)

    %{
      found: Enum.map(get_in(response, ["data", "searchHuddlz", "results"]) || [], & &1["title"]),
      errors: response["errors"]
    }
  end

  defp date_filter(period), do: String.replace(period, " ", "_")

  defp at(local, zone) do
    {:ok, moment} =
      (local <> ":00") |> NaiveDateTime.from_iso8601!() |> Huddlz.TimeZone.resolve_local(zone)

    DateTime.shift_zone!(moment, "Etc/UTC")
  end
end
