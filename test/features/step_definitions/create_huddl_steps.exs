defmodule CreateHuddlSteps do
  use Cucumber.StepDefinition
  import Huddlz.Generator
  import Huddlz.Test.Helpers.LocationSelection, only: [select_saved_location: 2]
  import PhoenixTest
  import ExUnit.Assertions
  alias Huddlz.Communities.Huddl
  require Ash.Query

  @tomorrow DateTime.utc_now() |> DateTime.add(1, :day)

  # Group-specific steps
  step "the following groups exist:", context do
    groups =
      context.datatable.maps
      |> Enum.map(fn group_data ->
        owner_email = group_data["owner_email"]

        owner =
          Enum.find(context.users, fn u ->
            to_string(u.email) == owner_email
          end)

        is_public = group_data["is_public"] == "true"

        if owner do
          generate(
            group(
              name: group_data["name"],
              owner_id: owner.id,
              is_public: is_public,
              actor: owner
            )
          )
        else
          raise "Owner not found for email: #{owner_email}"
        end
      end)

    Map.put(context, :groups, groups)
  end

  step "the following group memberships exist:", context do
    memberships =
      context.datatable.maps
      |> Enum.map(fn membership_data ->
        user_email = membership_data["user_email"]
        group_name = membership_data["group_name"]

        role =
          case membership_data["role"] do
            "organizer" -> :organizer
            "member" -> :member
            _ -> :member
          end

        user =
          Enum.find(context.users, fn u ->
            to_string(u.email) == user_email
          end)

        group =
          Enum.find(context.groups, fn g ->
            g && to_string(g.name) == group_name
          end)

        if user && group do
          # Find the owner to act as the actor for adding members
          owner = Enum.find(context.users, &(&1.id == group.owner_id))

          generate(
            group_member(
              group_id: group.id,
              user_id: user.id,
              role: role,
              actor: owner
            )
          )
        else
          nil
        end
      end)

    Map.put(context, :memberships, memberships)
  end

  # Navigation steps specific to groups and huddlz
  step "I visit the {string} group page", %{args: [group_name]} = context do
    groups = Map.get(context, :groups, [])

    group =
      Enum.find(groups, fn g ->
        g && to_string(g.name) == group_name
      end)

    if !group do
      raise "Group not found: #{group_name}. Available groups: #{inspect(Enum.map(groups, & &1.name))}"
    end

    session = context[:session] || context[:conn] || Phoenix.ConnTest.build_conn()
    session = visit(session, "/groups/#{group.slug}")

    context
    |> Map.merge(%{session: session, conn: session})
    |> Map.put(:current_group, group)
  end

  step "I visit the new huddl page for {string}", %{args: [group_name]} = context do
    group =
      Enum.find(context.groups, fn g ->
        g && to_string(g.name) == group_name
      end)

    session = context[:session] || context[:conn]
    session = visit(session, "/groups/#{group.slug}/huddlz/new")

    context
    |> Map.merge(%{session: session, conn: session})
    |> Map.put(:current_group, group)
  end

  step "I try to visit the new huddl page for {string}", %{args: [group_name]} = context do
    group =
      Enum.find(context.groups, fn g ->
        g && to_string(g.name) == group_name
      end)

    session = context[:session] || context[:conn]
    session = visit(session, "/groups/#{group.slug}/huddlz/new")

    # Check if we're on the new huddl page or got redirected
    has_form =
      try do
        assert_has(session, "*", text: "Schedule a huddl")
        true
      rescue
        _ -> false
      end

    if has_form do
      context
      |> Map.merge(%{session: session, conn: session})
      |> Map.put(:current_group, group)
    else
      context
      |> Map.merge(%{session: session, conn: session})
      |> Map.put(:redirected, true)
      |> Map.put(:current_group, group)
    end
  end

  # Huddl-specific visibility checks
  step "I should see a {string} button", %{args: [button_text]} = context do
    session = context[:session] || context[:conn]
    # Try to find either a link or button with the text
    try do
      assert_has(session, "a", text: button_text)
    rescue
      _ -> assert_has(session, "button", text: button_text)
    end

    context
  end

  step "I should not see a {string} button", %{args: [button_text]} = context do
    session = context[:session] || context[:conn]
    refute_has(session, "button", text: button_text)
    refute_has(session, "a", text: button_text)
    context
  end

  step "I should be on the new huddl page for {string}", %{args: [group_name]} = context do
    session = context[:session] || context[:conn]
    assert_has(session, "*", text: "Schedule a huddl")
    assert_has(session, "*", text: group_name)
    context
  end

  # Form interaction steps
  step "I fill in the huddl form with:", context do
    form_data =
      context.datatable.maps
      |> Enum.reduce(%{}, fn field_data, acc ->
        field = field_data["Field"]
        value = field_data["Value"]

        case field do
          "Title" ->
            Map.put(acc, "title", value)

          "Description" ->
            Map.put(acc, "description", value)

          "Date" ->
            date = parse_relative_date(value)
            Map.put(acc, "date", Date.to_iso8601(date))

          "Start Time" ->
            Map.put(acc, "start_time", value)

          "Duration" ->
            Map.put(acc, "duration_minutes", parse_duration_to_minutes(value))

          # Legacy support for old test format
          "Start Date & Time" ->
            start_dt = parse_relative_time(value)
            date = DateTime.to_date(start_dt)
            time = DateTime.to_time(start_dt)

            acc
            |> Map.put("date", Date.to_iso8601(date))
            |> Map.put("start_time", Time.to_iso8601(time) |> String.slice(0..4))
            |> Map.put("start_datetime", start_dt)

          "End Date & Time" ->
            # Calculate duration from the start datetime captured earlier in this table.
            # `field_data` here is only the current row, so we must read from `acc`.
            case Map.get(acc, "start_datetime") do
              nil ->
                acc

              start_dt ->
                end_dt = parse_relative_time(value)
                duration_minutes = DateTime.diff(end_dt, start_dt, :minute)
                Map.put(acc, "duration_minutes", Integer.to_string(duration_minutes))
            end

          "Huddl Type" ->
            event_type =
              case value do
                "In-Person" -> "in_person"
                "Virtual" -> "virtual"
                "Hybrid" -> "hybrid"
                _ -> "in_person"
              end

            Map.put(acc, "event_type", event_type)

          "Physical Location" ->
            Map.put(acc, "physical_location", value)

          "Virtual Link" ->
            Map.put(acc, "virtual_link", value)

          "Frequency" ->
            Map.put(acc, "frequency", value)

          "Repeat Until" ->
            repeat_until = parse_relative_time(value)
            Map.put(acc, "repeat_until", DateTime.to_iso8601(repeat_until))
        end
      end)

    Map.put(context, :form_data, form_data)
  end

  step "I submit the form", context do
    form_data = Map.get(context, :form_data, %{})
    session = context[:session] || context[:conn]

    # First, select the event type if provided to ensure proper field visibility
    session =
      if form_data["event_type"] do
        event_type_label =
          case form_data["event_type"] do
            "in_person" -> "In person"
            "virtual" -> "Virtual"
            "hybrid" -> "Hybrid"
            _ -> "In person"
          end

        choose(session, event_type_label)
      else
        session
      end

    # Fill in the form data
    session =
      Enum.reduce(form_data, session, fn {field, value}, session ->
        case field do
          "title" ->
            fill_in(session, "Title", with: value, exact: false)

          "description" ->
            fill_in(session, "Description", with: value, exact: false)

          "physical_location" ->
            # Physical Location now uses the SavedLocationPicker.
            # Create a saved location and simulate its selection via handle_info.
            group = context[:current_group]
            current_user = context[:current_user]

            location =
              Huddlz.Communities.GroupLocation
              |> Ash.Query.filter(group_id == ^group.id and (name == ^value or address == ^value))
              |> Ash.read_one!(authorize?: false)
              |> case do
                nil ->
                  Huddlz.Communities.GroupLocation
                  |> Ash.Changeset.for_create(:create, %{
                    name: value,
                    address: value,
                    latitude: 30.27,
                    longitude: -97.74,
                    time_zone: "America/Chicago",
                    group_id: group.id
                  })
                  |> Ash.create!(actor: current_user)

                location ->
                  location
              end

            # Simulate the SavedLocationPicker selecting this location
            select_saved_location(session, location)

          "virtual_link" ->
            fill_in(session, "Online link", with: value, exact: false)

          "date" ->
            fill_in(session, "Date", with: value, exact: false)

          "start_time" ->
            fill_in(session, "Start time", with: value, exact: false)

          "duration_minutes" ->
            select(session, "Duration", option: format_duration_option(value), exact: false)

          # Legacy fields - no longer used in the new form
          "starts_at" ->
            session

          "ends_at" ->
            session

          "frequency" ->
            select(session, "Frequency", option: value, exact: false)

          "repeat_until" ->
            fill_in(session, "Repeat until", with: value, exact: false)

          # Already handled above
          "event_type" ->
            session

          _ ->
            session
        end
      end)

    # Submit the form
    session = click_button(session, "Schedule huddl")

    Map.merge(context, %{session: session, conn: session})
  end

  step "I submit the form without filling it", context do
    session = context[:session] || context[:conn]
    session = click_button(session, "Schedule huddl")
    Map.merge(context, %{session: session, conn: session})
  end

  # Field visibility steps
  step "I should see {string} field", %{args: [field_label]} = context do
    session = context[:session] || context[:conn]
    assert_has(session, "label", text: field_label)
    context
  end

  step "I should not see {string} field", %{args: [field_label]} = context do
    session = context[:session] || context[:conn]
    refute_has(session, "label", text: field_label)
    context
  end

  step "I should not see a checkbox for {string}", %{args: [label]} = context do
    session = context[:session] || context[:conn]
    refute_has(session, "*", text: label)
    context
  end

  # Redirection and result steps
  step "I should be redirected to the {string} group page", %{args: [group_name]} = context do
    session = context[:session] || context[:conn]
    assert_has(session, "*", text: group_name)
    context
  end

  step "the huddl {string} should be created {int} times", %{args: [text, count]} = context do
    # Recurring instances are generated by a background job (RegenerateRecurringSeries);
    # run the queue before counting.
    Oban.drain_queue(queue: :default)

    huddlz =
      Huddl
      |> Ash.Query.filter(title == ^text)
      |> Ash.read!(actor: context.current_user, authorize?: true)

    assert length(huddlz) == count, "Expected #{count} huddlz, got #{length(huddlz)}"

    context
  end

  step "the huddl {string} should be {int} minutes long",
       %{args: [title, expected_minutes]} = context do
    huddl =
      Huddl
      |> Ash.Query.filter(title == ^title)
      |> Ash.read_one!(actor: context.current_user, authorize?: true)

    assert huddl != nil, "Huddl '#{title}' was not created"
    actual_minutes = DateTime.diff(huddl.ends_at, huddl.starts_at, :minute)

    assert actual_minutes == expected_minutes,
           "Expected huddl '#{title}' to be #{expected_minutes} minutes long, got #{actual_minutes}"

    context
  end

  step "the huddl should be created as private", context do
    # Find the most recently created huddl using the correct actor
    huddl =
      Huddl
      |> Ash.Query.filter(title == "Private Meeting")
      |> Ash.read_one!(actor: context.current_user, authorize?: true)

    assert huddl != nil, "Huddl 'Private Meeting' was not created"
    assert huddl.is_private == true
    context
  end

  step "I should see validation errors for required fields", context do
    session = context[:session] || context[:conn]
    assert_has(session, "*", text: "is required")
    context
  end

  step "I should remain on the new huddl page", context do
    session = context[:session] || context[:conn]
    assert_has(session, "*", text: "Schedule a huddl")
    context
  end

  # Helper functions
  defp parse_relative_time("Tomorrow at " <> time) do
    parse_relative_time("tomorrow at " <> time)
  end

  defp parse_relative_time("tomorrow at " <> time) do
    [hour_str, minute_str, period] =
      case String.split(time, ~r/[:\s]+/) do
        [h, m, p] -> [h, m, p]
        [h, p] -> [h, "00", p]
      end

    hour = String.to_integer(hour_str)
    minute = String.to_integer(minute_str)

    # Convert to 24-hour format
    hour =
      cond do
        period == "PM" and hour != 12 -> hour + 12
        period == "AM" and hour == 12 -> 0
        true -> hour
      end

    @tomorrow
    |> DateTime.add(hour, :hour)
    |> DateTime.add(minute, :minute)
  end

  # Always one month ahead but never two, whichever months those are.
  defp parse_relative_time("six weeks") do
    DateTime.utc_now() |> DateTime.add(42, :day)
  end

  defp parse_relative_time("two months") do
    DateTime.utc_now() |> DateTime.add(60, :day)
  end

  defp parse_relative_time("three months") do
    DateTime.utc_now() |> DateTime.add(90, :day)
  end

  # Parse relative date strings like "tomorrow"
  defp parse_relative_date("tomorrow") do
    Date.utc_today() |> Date.add(1)
  end

  defp parse_relative_date("today") do
    Date.utc_today()
  end

  defp parse_relative_date(date_str) do
    case Date.from_iso8601(date_str) do
      {:ok, date} -> date
      # Default to tomorrow
      _ -> Date.utc_today() |> Date.add(1)
    end
  end

  # Parse duration strings to minutes
  defp parse_duration_to_minutes("30 minutes"), do: "30"
  defp parse_duration_to_minutes("1 hour"), do: "60"
  defp parse_duration_to_minutes("1.5 hours"), do: "90"
  defp parse_duration_to_minutes("2 hours"), do: "120"
  defp parse_duration_to_minutes("2.5 hours"), do: "150"
  defp parse_duration_to_minutes("3 hours"), do: "180"
  defp parse_duration_to_minutes("4 hours"), do: "240"
  defp parse_duration_to_minutes("6 hours"), do: "360"

  defp parse_duration_to_minutes(minutes_str) when is_binary(minutes_str) do
    # Try to parse as integer
    case Integer.parse(minutes_str) do
      {minutes, _} -> Integer.to_string(minutes)
      # Default to 1 hour
      _ -> "60"
    end
  end

  defp parse_duration_to_minutes(minutes) when is_integer(minutes), do: Integer.to_string(minutes)

  # Format duration for select option
  defp format_duration_option("30"), do: "30 minutes"
  defp format_duration_option("60"), do: "1 hour"
  defp format_duration_option("90"), do: "1.5 hours"
  defp format_duration_option("120"), do: "2 hours"
  defp format_duration_option("150"), do: "2.5 hours"
  defp format_duration_option("180"), do: "3 hours"
  defp format_duration_option("240"), do: "4 hours"
  defp format_duration_option("360"), do: "6 hours"

  defp format_duration_option(minutes_str) do
    # Fallback to the closest option
    minutes = String.to_integer(minutes_str)

    cond do
      minutes <= 30 -> "30 minutes"
      minutes <= 60 -> "1 hour"
      minutes <= 90 -> "1.5 hours"
      minutes <= 120 -> "2 hours"
      minutes <= 150 -> "2.5 hours"
      minutes <= 180 -> "3 hours"
      minutes <= 240 -> "4 hours"
      true -> "6 hours"
    end
  end
end
