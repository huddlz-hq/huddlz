defmodule NotificationPreferencesSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import PhoenixTest

  step "I turn off {string}", %{args: [label]} = context do
    session = uncheck(session(context), label)
    Map.merge(context, %{session: session, conn: session})
  end

  step "I turn on {string}", %{args: [label]} = context do
    session = check(session(context), label)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the page confirms the change was saved", context do
    assert_has(session(context), "*", text: "Saved", exact: true)
    context
  end

  step "there is no Save button", context do
    refute_has(session(context), "button", text: "Save")
    context
  end

  step "{string} is off", %{args: [label]} = context do
    assert switch_state(session(context), label) == "false"
    context
  end

  step "{string} is on", %{args: [label]} = context do
    assert switch_state(session(context), label) == "true"
    context
  end

  step "the always-sent list names {string}", %{args: [label]} = context do
    assert_has(session(context), "#always-sent li", text: label)
    context
  end

  step "{string} has no switch", %{args: [label]} = context do
    assert switch_state(session(context), label) == nil
    context
  end

  step "{string} lists {string}", %{args: [list, expected]} = context do
    names =
      context
      |> session()
      |> page_html()
      |> Floki.parse_document!()
      |> Floki.find("[aria-labelledby=#{heading(list)}] .row-title")
      |> Enum.map_join(", ", &(&1 |> Floki.text() |> String.trim()))

    assert names == expected
    context
  end

  step "I add {string} to {string}", %{args: [time, list]} = context do
    in_list(context, list, &(&1 |> open_picker() |> click_button(time)))
  end

  # The page that was already open doesn't know.
  step "I add {string} to {string} on another device, with its email off",
       %{args: [time, list]} = context do
    other = visit(session(context), "/profile/notifications")

    in_list(%{session: other}, list, fn page ->
      page
      |> open_picker()
      |> click_button(time)
      |> click_button("[aria-label='Email: #{time} before']", "Email")
    end)

    context
  end

  step "I add {int} {string} to {string}", %{args: [number, unit, list]} = context do
    in_list(context, list, fn page ->
      page
      |> open_picker()
      |> fill_in("How many", with: number)
      |> select("Unit", option: unit)
      |> click_button("button[type=submit]", "Add")
    end)
  end

  step "I remove {string} from {string}", %{args: [time, list]} = context do
    in_list(context, list, &click_button(&1, "[aria-label='Remove #{time}']", ""))
  end

  step "I can't add another time to {string}", %{args: [list]} = context do
    in_list(context, list, fn page ->
      page |> refute_has("button", text: "Add a") |> assert_has("p", text: "That's all 5.")
    end)
  end

  step "I turn off the email {string} a huddl I'm going to", %{args: [time]} = context do
    in_list(
      context,
      "Reminders",
      &click_button(&1, "[aria-label='Email: #{time}']", "Email")
    )
  end

  step "the email {string} a huddl I'm going to is {word}", %{args: [time, state]} = context do
    pressed = to_string(state == "on")

    in_list(context, "Reminders", fn page ->
      assert_has(page, "button[aria-label='Email: #{time}'][aria-pressed=#{pressed}]")
    end)
  end

  step "nothing on the page mentions a phone", context do
    refute_has(session(context), "main", text: "Phone")
    context
  end

  # A list is open to add to until something is added.
  defp open_picker(page), do: click_button(page, "Add a")

  defp in_list(context, list, fun) do
    session = within(session(context), "[aria-labelledby=#{heading(list)}]", fun)
    Map.merge(context, %{session: session, conn: session})
  end

  defp heading("New huddlz in your groups"), do: "coming_up_times-title"
  defp heading("Reminders"), do: "reminder_times-title"

  defp session(context), do: context[:session] || context[:conn]

  # Follow the visible label to its switch and read the switch's state:
  # "true" / "false", or nil when nothing labelled that way is a switch.
  defp switch_state(session, label) do
    document = Floki.parse_document!(page_html(session))

    document
    |> Floki.find("label")
    |> Enum.find(fn node -> String.trim(Floki.text(node)) == label end)
    |> case do
      nil ->
        nil

      node ->
        [id] = Floki.attribute(node, "for")

        case Floki.find(document, "##{id}[role=switch]") do
          [switch] -> switch |> Floki.attribute("aria-checked") |> List.first()
          [] -> nil
        end
    end
  end

  defp page_html(%PhoenixTest.Live{view: view}), do: Phoenix.LiveViewTest.render(view)
  defp page_html(%PhoenixTest.Static{conn: conn}), do: conn.resp_body
end
