defmodule PushNotificationsSteps do
  @moduledoc """
  The phone is played through the API the app uses, and Apple's push service
  is the only thing faked. It is faked by what Apple would receive.
  """
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import HuddlzWeb.ApiCase, only: [authenticated_conn: 2]
  import Phoenix.ConnTest, only: [build_conn: 0, dispatch: 5, json_response: 2, response: 2]
  import PhoenixTest, only: [click_button: 3, visit: 2, within: 3]

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Notifications.Apns
  alias Huddlz.Test.Helpers.HuddlTime

  @phone_token String.duplicate("a1b2", 16)

  # ===== Arranging and acting =====

  step "Maya is going to the huddl {string}", %{args: [title]} = context do
    organizer = generate(user(display_name: "Riley"))

    maya =
      generate(user_with_password(display_name: "Maya"))
      |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

    group = generate(group(owner_id: organizer.id, is_public: true, actor: organizer))

    huddl =
      generate(
        huddl(
          title: title,
          group_id: group.id,
          actor: organizer,
          is_private: false,
          date: Date.add(eastern_today(), 2)
        )
      )

    Communities.rsvp_huddl!(huddl, actor: maya)

    Map.merge(context, %{maya: maya, organizer: organizer, huddl: huddl})
  end

  step "Maya has notifications on in the app", context do
    scenario = self()

    Req.Test.stub(Apns, fn conn ->
      send(scenario, {:push, conn.request_path, conn |> Req.Test.raw_body() |> Jason.decode!()})
      Plug.Conn.send_resp(conn, 200, "")
    end)

    context = Map.put(context, :device_id, turn_notifications_on(context.maya))
    # Whatever RSVPing sent is not what the scenario is about.
    forget_deliveries()
    context
  end

  step "Maya turns off {string} in the app", %{args: [label]} = context do
    %{"key" => key} = context.maya |> push_settings() |> switch(label)

    settings =
      context.maya
      |> api(:patch, "/push_settings", %{data: %{preferences: %{key => false}}})
      |> json_response(200)

    refute switch(settings, label)["enabled"]
    context
  end

  step "Maya turns notifications off in the app", context do
    context.maya |> api(:delete, "/push_devices/#{context.device_id}") |> response(200)
    context
  end

  step "Theo signs in on Maya's phone and turns notifications on", context do
    turn_notifications_on(generate(user(display_name: "Theo")))
    context
  end

  step "Maya sets a new password on the website", context do
    context.maya
    |> Ash.Changeset.for_update(
      :change_password,
      %{
        current_password: "Password123!",
        password: "NewPassword456!",
        password_confirmation: "NewPassword456!"
      },
      actor: context.maya
    )
    |> Ash.update!()

    context
  end

  step "Maya has deleted the app", context do
    scenario = self()

    Req.Test.stub(Apns, fn conn ->
      send(scenario, {:push, conn.request_path, conn |> Req.Test.raw_body() |> Jason.decode!()})

      gone = %{
        reason: "Unregistered",
        timestamp: DateTime.to_unix(DateTime.utc_now(), :millisecond)
      }

      Plug.Conn.send_resp(conn, 410, Jason.encode!(gone))
    end)

    context
  end

  step "the one-hour reminder for {string} goes out", %{args: [title]} = context do
    remind(context, title, 60)
  end

  step "the 24-hour reminder for {string} goes out", %{args: [title]} = context do
    remind(context, title, 24 * 60)
  end

  step "{string} is {int} hours away and its reminders go out",
       %{args: [title, hours]} = context do
    remind(context, title, hours * 60)
  end

  step "Maya chose to be reminded {int} hours before", %{args: [hours]} = context do
    Huddlz.Accounts.choose_times!(context.maya, %{reminder_times: [hours * 60]},
      actor: context.maya
    )

    context
  end

  step "Maya turns off the phone {string} a huddl she's going to on the website",
       %{args: [time]} = context do
    build_conn()
    |> login(context.maya)
    |> visit("/profile/notifications")
    |> within(
      "[aria-labelledby=reminder_times-title]",
      &click_button(&1, "[aria-label='Phone: #{time}']", "Phone")
    )

    context
  end

  step "the organizer cancels {string}", %{args: [title]} = context do
    assert context.huddl.title == title
    Communities.cancel_huddl!(context.huddl, nil, actor: context.organizer)
    deliver_queued(context)
  end

  # ===== Outcomes =====

  step "Maya's phone shows {string}", %{args: [title]} = context do
    assert [{path, notification}] = context.pushes
    assert path == "/3/device/#{@phone_token}"
    assert notification["aps"]["alert"]["title"] == title
    context
  end

  step "tapping it opens {string}", %{args: [title]} = context do
    assert [{_path, %{"huddl_id" => huddl_id}}] = context.pushes
    assert context.huddl.title == title
    assert huddl_id == context.huddl.id
    context
  end

  step "Maya's phone stays quiet", context do
    assert context.pushes == []
    context
  end

  step "the phone stays quiet", context do
    assert context.pushes == []
    context
  end

  step "huddlz tried Maya's phone only once", context do
    assert [_only_one] = context.pushes
    context
  end

  step "Maya is also emailed {string}", %{args: [subject]} = context do
    assert subject in for(
             email <- context.emails,
             {_name, to} <- email.to,
             to == to_string(context.maya.email),
             do: email.subject
           )

    context
  end

  step "the app has a switch for {string}", %{args: [label]} = context do
    assert context.maya |> push_settings() |> switch(label)
    context
  end

  step "the app offers no switch for {string}", %{args: [label]} = context do
    settings = push_settings(context.maya)

    refute switch(settings, label)
    assert label in labels(settings["always_sent"])
    context
  end

  step "these are on in the app:", context do
    assert_switches(context, true)
  end

  step "these are off in the app:", context do
    assert_switches(context, false)
  end

  step "the app does not mention {string}", %{args: [label]} = context do
    settings = push_settings(context.maya)
    refute label in labels(settings["switches"] ++ settings["always_sent"])
    context
  end

  # ===== The phone =====

  defp turn_notifications_on(user) do
    user
    |> api(:post, "/push_devices", %{
      data: %{type: "push_device", attributes: %{platform: "ios", token: @phone_token}}
    })
    |> json_response(201)
    |> get_in(["data", "id"])
  end

  defp push_settings(user), do: user |> api(:get, "/push_settings") |> json_response(200)

  defp switch(settings, label), do: Enum.find(settings["switches"], &(&1["label"] == label))

  defp labels(items), do: Enum.map(items, & &1["label"])

  defp assert_switches(context, enabled?) do
    expected = context.datatable.raw |> List.flatten() |> Enum.map(&String.trim/1)

    offered =
      for %{"enabled" => ^enabled?, "label" => label} <- push_settings(context.maya)["switches"],
          do: label

    assert expected -- offered == []
    context
  end

  defp api(user, method, path, body \\ nil) do
    build_conn()
    |> authenticated_conn(user)
    |> Plug.Conn.put_req_header("content-type", "application/vnd.api+json")
    |> Plug.Conn.put_req_header("accept", "application/vnd.api+json")
    |> dispatch(HuddlzWeb.Endpoint, method, "/api/json" <> path, body && Jason.encode!(body))
  end

  # ===== Delivery =====

  defp remind(context, title, minutes) do
    assert context.huddl.title == title

    HuddlTime.arrive(context.huddl, minutes)
    Huddlz.ObanTriggers.run!(Huddl, :send_reminders)
    deliver_queued(context)
  end

  defp deliver_queued(context) do
    drain()
    pushes = received_pushes()
    emails = received_emails()

    context
    |> Map.update(:pushes, pushes, &(&1 ++ pushes))
    |> Map.update(:emails, emails, &(&1 ++ emails))
  end

  defp forget_deliveries do
    drain()
    received_pushes()
    received_emails()
  end

  defp drain do
    Oban.drain_queue(queue: :notifications)
    Oban.drain_queue(queue: :push, with_recursion: true)
  end

  defp received_pushes do
    receive do
      {:push, path, body} -> [{path, body} | received_pushes()]
    after
      0 -> []
    end
  end

  defp received_emails do
    receive do
      {:email, email} -> [email | received_emails()]
    after
      0 -> []
    end
  end
end
