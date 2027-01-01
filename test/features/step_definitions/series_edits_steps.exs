defmodule SeriesEditsSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import PhoenixTest

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Storage.Local

  @sundays [~D[2030-09-01], ~D[2030-09-08], ~D[2030-09-15], ~D[2030-09-22], ~D[2030-09-29]]

  step "a series runs every Sunday at 6:00 PM until the 29th", context do
    [owner, member] = for _ <- 1..2, do: generate(user())

    group =
      generate(
        group(
          name: "Board Gamers",
          owner_id: owner.id,
          time_zone: "America/New_York",
          actor: owner
        )
      )

    generate(group_member(group_id: group.id, user_id: member.id, actor: owner))

    generate(
      huddl(
        title: "Catan",
        group_id: group.id,
        event_type: :virtual,
        virtual_link: "https://example.com/catan",
        date: hd(@sundays),
        start_time: ~T[18:00:00],
        duration_minutes: 60,
        is_recurring: true,
        frequency: "weekly",
        repeat_until: List.last(@sundays),
        actor: owner
      )
    )

    Oban.drain_queue(queue: :default)
    context = Map.merge(context, %{owner: owner, member: member, group: group})
    [first, second, third | _] = dates = dates(context)
    assert Enum.map(dates, &local/1) == Enum.map(@sundays, &{&1, ~T[18:00:00]})

    Map.merge(context, %{
      first: first,
      second: second,
      third: third,
      dates: dates,
      count: length(dates)
    })
  end

  step "its second date was moved to Tuesday at 8:30 PM with a limit of 5, and a visitor is going to it",
       context do
    Communities.update_huddl!(
      context.second,
      %{date: ~D[2030-09-10], start_time: ~T[20:30:00], duration_minutes: 60, max_attendees: 5},
      actor: context.owner
    )

    visitor = generate(user())
    Communities.rsvp_huddl!(context.second, actor: visitor)
    Map.put(context, :visitor, visitor)
  end

  step "its third date was cancelled", context do
    Communities.cancel_huddl!(context.third, nil, actor: context.owner)
    emails_since()
    context
  end

  step "the organizer renames the whole series", context do
    edit_series(context, &fill_in(&1, "Title", with: "Settlers of Catan"))
  end

  step "the organizer changes the description of the whole series", context do
    edit_series(context, &fill_in(&1, "Description", with: "Bring snacks."))
  end

  step "the organizer sets a limit of 20 for the whole series", context do
    edit_series(context, &fill_in(&1, "Max attendees", with: "20", exact: false))
  end

  step "its {word} date has a cover of its own", %{args: [which]} = context do
    date = Map.fetch!(context, String.to_existing_atom(which))
    path = "/uploads/huddl_cover_images/#{date.id}/own.jpg"
    fixture = own_cover(which)
    {:ok, ^path} = Local.put(fixture, path, "image/jpeg")

    Communities.create_huddl_cover_image!(
      %{
        filename: "own.jpg",
        content_type: "image/jpeg",
        size_bytes: File.stat!(fixture).size,
        storage_path: path,
        thumbnail_path: path,
        huddl_id: date.id
      },
      actor: context.owner
    )

    context
  end

  step "the organizer picks a new cover for the whole series", context do
    pick_cover(context, &click_button(&1, "Whole series"))
  end

  step "the organizer picks a new cover for the first date only", context do
    pick_cover(context, & &1)
  end

  step "they are warned that it replaces the cover of every later date", context do
    assert_has(context.session, "[role=status]",
      text: "replacing any cover you chose for a single date"
    )

    context
  end

  step "they are not warned about the later dates", context do
    refute_has(context.session, "[role=status]",
      text: "replacing any cover you chose for a single date"
    )

    context
  end

  step "they save it", context, do: save(context)
  step "they save it again", context, do: save(context)

  step "saving it fails partway through the later dates", context do
    copies = :counters.new(1, [])

    Mox.stub(Huddlz.MockStorage, :copy, fn source, path, type ->
      :counters.add(copies, 1, 1)
      if :counters.get(copies, 1) > 3, do: {:error, :down}, else: Local.copy(source, path, type)
    end)

    session = click_button(context.session, "Save changes")
    Mox.stub_with(Huddlz.MockStorage, Local)
    Map.put(context, :session, session)
  end

  step "they are told that the cover could not be saved", context do
    assert_has(context.session, "#flash-error", text: "The cover could not be saved")
    context
  end

  step "the second date is the only one with a cover", context do
    assert Enum.map(on(context), &shown_cover(&1, context)) ==
             [nil, File.read!(own_cover("second")), nil, nil]

    context
  end

  step "every date shows the new cover", context do
    for date <- on(context), do: assert(shown_cover(date, context) == context.new_cover)
    context
  end

  step "only the first date shows the new cover", context do
    [first, second | later] = on(context)
    assert shown_cover(first, context) == context.new_cover
    assert shown_cover(second, context) == File.read!(own_cover("second"))
    assert Enum.map(later, &shown_cover(&1, context)) == [nil, nil]
    context
  end

  step "the organizer extends the series by 2 weeks", context do
    edit_series(context, &extend/1)
  end

  step "the organizer extends the series by 2 weeks from its second date", context do
    edit_series(context, &extend/1, context.second)
  end

  step "the organizer moves the whole series to 7:00 PM", context do
    edit_series(context, &fill_in(&1, "Start time", with: "19:00", exact: false))
  end

  step "the organizer moves the whole series to 7:00 PM from its second date", context do
    edit_series(context, &fill_in(&1, "Start time", with: "19:00", exact: false), context.second)
  end

  step "the organizer makes the whole series last 2 hours", context do
    edit_series(context, &select(&1, "Duration", option: "2 hours"))
  end

  step "the organizer makes the whole series last 2 hours from its second date", context do
    edit_series(context, &select(&1, "Duration", option: "2 hours"), context.second)
  end

  step "the organizer moves the whole series to Mondays, until the 30th", context do
    edit_series(context, fn session ->
      session
      |> fill_in("Date", with: "2030-09-02", exact: false)
      |> fill_in("Repeat until", with: "2030-09-30", exact: false)
    end)
  end

  step "the organizer makes the series repeat every two weeks", context,
    do: repeat_every_two_weeks(context)

  step "the series was changed to repeat every two weeks", context,
    do: repeat_every_two_weeks(context)

  step "the organizer types a new name before choosing the whole series", context do
    context.conn
    |> login(context.owner)
    |> visit("/groups/#{context.group.slug}/huddlz/#{context.first.id}/edit")
    |> fill_in("Title", with: "Settlers of Catan")
    |> click_button("Whole series")
    |> then(&save(Map.put(context, :session, &1)))
  end

  step "the organizer picks every two weeks, types a new name with one date chosen, and goes back to the whole series",
       context do
    edit_series(context, fn session ->
      session
      |> change(frequency: "every_two_weeks")
      |> click_button("Just this huddl")
      |> change(title: "Settlers of Catan")
      |> click_button("Whole series")
    end)
  end

  step "every date has the new name", context do
    assert Enum.all?(on(context), &(to_string(&1.title) == "Settlers of Catan"))
    context
  end

  step "every date has the new description", context do
    assert Enum.all?(on(context), &(&1.description == "Bring snacks."))
    context
  end

  step "every date has a limit of 20", context do
    assert Enum.all?(on(context), &(&1.max_attendees == 20))
    context
  end

  step "the second date is still on Tuesday at 8:30 PM", context do
    assert local(current(context.second, context)) == {~D[2030-09-10], ~T[20:30:00]}
    context
  end

  step "the second date is still on Tuesday at 8:30 PM with a limit of 5", context do
    second = current(context.second, context)
    assert {local(second), second.max_attendees} == {{~D[2030-09-10], ~T[20:30:00]}, 5}
    context
  end

  step "the second date still has a limit of 5", context do
    assert current(context.second, context).max_attendees == 5
    context
  end

  step "the third date is still cancelled", context do
    assert Huddl.cancelled?(current(context.third, context))
    refute Enum.any?(on(context), &(elem(local(&1), 0) == ~D[2030-09-15]))
    context
  end

  step "the third date is still cancelled, with its own cover", context do
    third = current(context.third, context)
    assert Huddl.cancelled?(third)
    assert shown_cover(third, context) == File.read!(own_cover("third"))
    context
  end

  step "the 2 new dates have the cover of the first date", context do
    new = context |> dates() |> Enum.drop(context.count)

    assert Enum.map(new, &shown_cover(&1, context)) ==
             List.duplicate(File.read!(own_cover("first")), 2)

    context
  end

  step "the second date still has its own cover", context do
    second = current(context.second, context)
    assert shown_cover(second, context) == File.read!(own_cover("second"))
    context
  end

  step "every date is at 7:00 PM, on the day it was on", context do
    assert Enum.map(on(context), &local/1) == at_seven([1, 10, 22, 29])
    context
  end

  step "every date from the second is at 7:00 PM, on the day it was on", context do
    assert context |> on() |> Enum.drop(1) |> Enum.map(&local/1) == at_seven([10, 22, 29])
    context
  end

  step "every date lasts 2 hours", context do
    assert Enum.map(on(context), &minutes/1) == [120, 120, 120, 120]
    context
  end

  step "every date from the second lasts 2 hours", context do
    assert Enum.map(on(context), &minutes/1) == [60, 120, 120, 120]
    context
  end

  step "the last date is still on Sunday at 6:00 PM", context do
    assert local(List.last(on(context))) == {~D[2030-09-29], ~T[18:00:00]}
    context
  end

  step "every date that is on is on Monday at 6:00 PM", context do
    assert Enum.map(on(context), &local/1) ==
             for(day <- [2, 9, 23, 30], do: {Date.new!(2030, 9, day), ~T[18:00:00]})

    context
  end

  step "only the first and last dates are on", context do
    assert Enum.map(on(context), &local/1) ==
             for(day <- [1, 29], do: {Date.new!(2030, 9, day), ~T[18:00:00]})

    context
  end

  step "the series has 2 new dates, on Sunday at 6:00 PM", context do
    dates = dates(context)
    assert length(dates) == context.count + 2

    assert Enum.map(Enum.take(dates, -2), &local/1) ==
             [{~D[2030-10-06], ~T[18:00:00]}, {~D[2030-10-13], ~T[18:00:00]}]

    context
  end

  step "the visitor gets one email, saying the title changed", context do
    assert [email] = to(context.emails, context.visitor)
    assert email.text_body =~ "What changed: the title."
    context
  end

  step "the visitor gets one email, saying the end time changed", context do
    assert [email] = to(context.emails, context.visitor)
    assert email.text_body =~ "What changed: the end time."
    context
  end

  step "the visitor gets one email, saying the start time changed", context do
    assert [email] = to(context.emails, context.visitor)
    assert email.text_body =~ "the start time"
    context
  end

  step "nobody gets an email", context do
    assert context.emails == []
    context
  end

  step "the member gets one email, about 2 more dates", context do
    assert [%{subject: "2 more dates in Board Gamers: Catan"}] =
             to(context.emails, context.member)

    context
  end

  step "the visitor gets no email", context do
    assert to(context.emails, context.visitor) == []
    context
  end

  defp at_seven(days), do: for(day <- days, do: {Date.new!(2030, 9, day), ~T[19:00:00]})

  defp extend(session), do: fill_in(session, "Repeat until", with: "2030-10-13", exact: false)

  defp edit_series(context, edit, huddl \\ nil) do
    context.conn
    |> login(context.owner)
    |> visit("/groups/#{context.group.slug}/huddlz/#{(huddl || context.first).id}/edit")
    |> click_button("Whole series")
    |> edit.()
    |> then(&save(Map.put(context, :session, &1)))
  end

  # Sends what is on the page, like a browser. `select` and `fill_in` also send what
  # they filled in before, even once its field is gone.
  defp change(session, fields) do
    unwrap(session, fn view ->
      view
      |> Phoenix.LiveViewTest.form("#huddl-form", form: fields)
      |> Phoenix.LiveViewTest.render_change()
    end)
  end

  defp repeat_every_two_weeks(context),
    do: edit_series(context, &select(&1, "Frequency", option: "Every two weeks"))

  defp save(context) do
    context.session
    |> click_button("Save changes")
    |> assert_has("#flash-info", text: "Huddl updated.")

    Map.put(context, :emails, emails_since())
  end

  defp pick_cover(context, scope) do
    session =
      context.conn
      |> login(context.owner)
      |> visit("/groups/#{context.group.slug}/huddlz/#{context.first.id}/edit")
      |> scope.()
      |> upload("Cover image", "test/fixtures/tall_red_blue.png")

    Phoenix.LiveViewTest.render_async(session.view, 5_000)
    session = assert_has(session, "button", text: "Discard")

    [url] =
      session.view
      |> Phoenix.LiveViewTest.render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#huddl-cover-upload img")
      |> LazyHTML.attribute("src")

    Map.merge(context, %{session: session, new_cover: served(url, context)})
  end

  defp own_cover("first"), do: "test/fixtures/camera_orientation.jpg"
  defp own_cover("second"), do: "test/fixtures/test_image.jpg"
  defp own_cover("third"), do: "test/fixtures/detailed_progression.jpg"

  # A date has one cover at a time: taking it off never brings back an earlier one.
  defp shown_cover(date, context) do
    ExUnit.Callbacks.on_exit({:cover, date.id}, fn ->
      File.rm_rf!("priv/static/uploads/huddl_cover_images/#{date.id}")
    end)

    %{display_image_url: url} = Ash.load!(date, :display_image_url, actor: context.owner)
    covers = Communities.list_huddl_cover_images!(date.id, actor: context.owner)
    assert length(covers) == if(url, do: 1, else: 0)
    if url, do: served(url, context)
  end

  defp served(url, context) do
    context.conn
    |> login(context.owner)
    |> Phoenix.ConnTest.dispatch(HuddlzWeb.Endpoint, :get, url, nil)
    |> Phoenix.ConnTest.response(200)
  end

  defp dates(context) do
    Huddl |> Ash.read!(actor: context.owner) |> Enum.sort_by(& &1.starts_at, DateTime)
  end

  defp on(context), do: Enum.reject(dates(context), &Huddl.cancelled?/1)

  defp current(huddl, context), do: Communities.get_huddl!(huddl.id, actor: context.owner)

  defp local(huddl) do
    starts_at = DateTime.shift_zone!(huddl.starts_at, "America/New_York")
    {DateTime.to_date(starts_at), DateTime.to_time(starts_at)}
  end

  defp minutes(huddl), do: DateTime.diff(huddl.ends_at, huddl.starts_at, :minute)

  defp to(emails, person), do: Enum.filter(emails, &(&1.to == [{"", to_string(person.email)}]))

  defp emails_since do
    Oban.drain_queue(queue: :default)
    Oban.drain_queue(queue: :notifications)
    received([])
  end

  defp received(emails) do
    receive do
      {:email, email} -> received([email | emails])
    after
      0 -> emails
    end
  end
end
