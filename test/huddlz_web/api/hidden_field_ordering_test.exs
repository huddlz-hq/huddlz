defmodule HuddlzWeb.Api.HiddenFieldOrderingTest do
  @moduledoc """
  A field that a field policy hides from some callers must not order a listing:
  the order would reveal it, and so would the pagination cursor, which carries
  the sort values of the last row on the page.

  The audit at the bottom keeps that true for the next hidden field.
  """

  use HuddlzWeb.ApiCase, async: true

  alias Huddlz.Communities.Huddl

  @hidden_fields ~w(
    turnout_in_room turnout_on_call turnout_recorded_at turnout_skipped_at
    turnout_total show_rate cancellation_reason visible_virtual_link
  )

  setup do
    owner = generate(user())
    member = generate(user())

    {group, _members} =
      generate_group_with_members(owner: owner, members: [%{user: member, role: :member}])

    starts_at = DateTime.add(DateTime.utc_now(), -2, :day)

    ended =
      generate(
        past_huddl(
          group_id: group.id,
          creator_id: owner.id,
          starts_at: starts_at,
          ends_at: DateTime.add(starts_at, 1, :hour)
        )
      )

    Huddlz.Communities.record_turnout!(ended, %{in_room: 7}, actor: owner)
    generate(huddl(group_id: group.id, actor: owner))

    %{owner: owner, member: member, group: group}
  end

  describe "JSON:API huddl listings" do
    test "refuse an ordering by a hidden field, whoever asks", context do
      %{conn: conn, owner: owner, member: member, group: group} = context

      routes = [
        "/api/json/huddlz?date_filter=all",
        "/api/json/huddlz/upcoming?",
        "/api/json/huddlz/past?",
        "/api/json/huddlz/by_group?group_id=#{group.id}"
      ]

      callers = [conn, authenticated_conn(conn, member), authenticated_conn(conn, owner)]

      for caller <- callers, route <- routes, field <- @hidden_fields, direction <- ["", "-"] do
        path = "#{route}&sort=#{direction}#{field}&page[limit]=1"
        response = caller |> get(path) |> json_response(400)

        assert [%{"code" => "invalid_sort", "source" => %{"parameter" => "sort"}}] =
                 response["errors"],
               "expected #{path} to be refused"

        refute Map.has_key?(response, "links")
      end

      compound =
        conn
        |> get("/api/json/huddlz?date_filter=all&sort=starts_at,turnout_in_room&page[limit]=1")
        |> json_response(400)

      assert [%{"code" => "invalid_sort", "source" => %{"parameter" => "sort"}}] =
               compound["errors"]

      refute Map.has_key?(compound, "links")
    end

    test "answer every other ordering without a server error", %{conn: conn, group: group} do
      routes = [
        "/api/json/huddlz?date_filter=all",
        "/api/json/huddlz/by_group?group_id=#{group.id}"
      ]

      for route <- routes, field <- public_field_names(Huddl), direction <- ["", "-"] do
        conn = get(conn, "#{route}&sort=#{direction}#{field}&page[limit]=1")

        assert conn.status in [200, 400],
               "sort=#{direction}#{field} on #{route} answered #{conn.status}"
      end
    end

    test "the documented orderings leave hidden fields out", %{conn: conn} do
      schema = conn |> get("/api/json/open_api") |> response(200) |> Jason.decode!()

      for path <- ~w(/api/json/huddlz /api/json/huddlz/past) do
        parameters = get_in(schema, ["paths", path, "get", "parameters"])
        [sort] = Enum.filter(parameters, &(&1["name"] == "sort"))
        pattern = Regex.compile!(sort["schema"]["pattern"])

        assert Regex.match?(pattern, "starts_at")
        for field <- @hidden_fields, do: refute(Regex.match?(pattern, field))
      end
    end
  end

  describe "JSON:API artwork" do
    test "a listing cannot be ordered by an image address", %{conn: conn, member: member} do
      for {caller, path} <- [
            {conn, "/api/json/huddlz?date_filter=all&sort=image_url"},
            {conn, "/api/json/groups?sort=image_url"},
            {authenticated_conn(conn, member), "/api/json/huddl_attendees/mine?sort=picture_url"}
          ] do
        response = caller |> get(path) |> json_response(400)

        assert [%{"code" => "invalid_sort", "source" => %{"parameter" => "sort"}}] =
                 response["errors"]
      end
    end
  end

  describe "GraphQL huddl listings" do
    test "offer no ordering by a hidden field", %{conn: conn} do
      orderings =
        conn
        |> gql_post(~s|{ __type(name: "HuddlSortField") { enumValues { name } } }|)
        |> json_response(200)
        |> get_in(["data", "__type", "enumValues"])
        |> Enum.map(& &1["name"])

      assert "STARTS_AT" in orderings
      for field <- @hidden_fields, do: refute(String.upcase(field) in orderings)
    end

    test "refuse an ordering by a hidden field, whoever asks", context do
      %{conn: conn, owner: owner, member: member, group: group} = context

      queries = [
        ~s|searchHuddlz(dateFilter: "all", first: 1, sort: $sort) { results { id } endKeyset }|,
        ~s|upcomingHuddlz(sort: $sort) { id }|,
        ~s|pastHuddlz(sort: $sort) { id }|,
        ~s|huddlzInGroup(groupId: "#{group.id}", first: 1, sort: $sort) { results { id } endKeyset }|
      ]

      callers = [conn, authenticated_conn(conn, member), authenticated_conn(conn, owner)]

      for caller <- callers, query <- queries, field <- @hidden_fields do
        document = "query($sort: [HuddlSortInput]) { #{query} }"
        variables = %{"sort" => [%{"field" => String.upcase(field)}]}
        response = caller |> gql_post(document, variables) |> json_response(200)

        assert [_ | _] = response["errors"], "expected #{field} to be refused on #{query}"
        assert is_nil(response["data"])
      end
    end
  end

  describe "every resource" do
    test "a field behind a restrictive field policy cannot order a listing" do
      assert :turnout_in_room in restricted_fields(Huddl)

      for resource <- resources(), name <- restricted_fields(resource) do
        assert %{sortable?: false} = Ash.Resource.Info.field(resource, name), """
        #{inspect(resource)}.#{name} sits behind a field policy that hides it from some
        callers, yet it can order a listing. An ordering reveals the value, and so
        does the pagination cursor. Declare the field `sortable? false`.
        """
      end
    end

    test "a public calculation the database cannot order is declared unsortable" do
      for resource <- resources(),
          AshJsonApi.Resource in Spark.extensions(resource),
          %{calculation: {module, _opts}} = calculation <-
            Ash.Resource.Info.public_calculations(resource),
          not function_exported?(module, :expression, 2) do
        refute calculation.sortable?, """
        #{inspect(resource)}.#{calculation.name} is calculated in Elixir, so the database
        cannot order by it, and JSON:API answers a sort on it with a server error.
        Declare the calculation `sortable? false`.
        """
      end
    end

    test "a public expression calculation referencing an unsortable field is declared unsortable" do
      for resource <- resources(),
          %{
            sortable?: true,
            calculation: {Ash.Resource.Calculation.Expression, opts}
          } = calculation <- Ash.Resource.Info.public_calculations(resource) do
        assert :ok = Ash.Sort.validate_expression_refs(resource, opts[:expr]), """
        #{inspect(resource)}.#{calculation.name} references an unsortable field, so it
        should itself be declared `sortable? false` rather than advertised as sortable.
        """
      end
    end
  end

  defp resources do
    :huddlz
    |> Application.fetch_env!(:ash_domains)
    |> Enum.flat_map(&Ash.Domain.Info.resources/1)
  end

  # Every field named by a field policy that does more than let everyone through.
  # Bypasses only ever add access, so they hide nothing.
  defp restricted_fields(resource) do
    resource
    |> Ash.Policy.Info.field_policies()
    |> Enum.reject(&(&1.bypass? or lets_everyone_through?(&1)))
    |> Enum.flat_map(& &1.fields)
    |> Enum.uniq()
  end

  defp lets_everyone_through?(field_policy) do
    unconditional_condition?(field_policy.condition) and
      field_policy.policies != [] and
      Enum.all?(field_policy.policies, fn check ->
        check.type == :authorize_if and check.check_module == Ash.Policy.Check.Static and
          check.check_opts[:result] == true
      end)
  end

  defp unconditional_condition?(conditions) do
    Enum.all?(List.wrap(conditions), fn
      {Ash.Policy.Check.Static, opts} -> opts[:result] == true
      _ -> false
    end)
  end

  defp public_field_names(resource) do
    for field <-
          Ash.Resource.Info.public_attributes(resource) ++
            Ash.Resource.Info.public_calculations(resource) ++
            Ash.Resource.Info.public_aggregates(resource),
        do: field.name
  end
end
