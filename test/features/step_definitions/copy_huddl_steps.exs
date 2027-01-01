defmodule CopyHuddlSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.CopySuggestion
  alias Huddlz.Storage.HuddlCoverImages
  alias Huddlz.Storage.Local

  # Steps that set up a group and a huddl to copy live with the API's copy
  # feature (copy_huddl_api_steps.exs); they sign the organizer in for both.

  step "I organize a group with an upcoming huddl {string}", %{args: [title]} = context do
    owner = generate(user())
    group = generate(group(actor: owner, owner_id: owner.id, is_public: true))

    source =
      generate(
        huddl(title: title, group_id: group.id, actor: owner, date: Date.add(eastern_today(), 5))
      )

    Map.merge(context, %{
      owner: owner,
      group: group,
      source: source,
      conn: login(context.conn, owner)
    })
  end

  step "a group I help organize has an upcoming online huddl {string}",
       %{args: [title]} = context do
    owner = generate(user())
    group = generate(group(actor: owner, owner_id: owner.id, is_public: true))
    organizer = generate(user())

    membership =
      generate(
        group_member(group_id: group.id, user_id: organizer.id, role: "organizer", actor: owner)
      )

    source =
      generate(
        huddl(
          title: title,
          description: "Bring whatever you are stuck on and pair with someone on it.",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/remote-pairing",
          max_attendees: 30,
          date: Date.add(eastern_today(), 5)
        )
      )

    Map.merge(context, %{
      owner: owner,
      group: group,
      source: source,
      membership: membership,
      conn: login(context.conn, organizer)
    })
  end

  step "I lose my organizer role", context do
    demote(context)
    context
  end

  step "my organizer role changes before the scheduling page hears about it", context do
    Communities.change_member_role!(context.membership, :member,
      actor: context.owner,
      return_notifications?: true
    )

    context
  end

  step "that huddl is deleted", context do
    Ash.destroy!(context.source, authorize?: false)
    context
  end

  # The role goes between the page reading the huddl and the form being
  # validated: right after the first time the huddl is read.
  step "I lose my organizer role just as I open a copy of that huddl", context do
    path = "/groups/#{context.group.slug}/huddlz/new?copy=#{context.source.id}"

    page =
      after_huddl_read(
        self(),
        1,
        fn -> demote(context) end,
        fn ->
          context.conn
          |> Phoenix.ConnTest.dispatch(HuddlzWeb.Endpoint, :get, path)
          |> Phoenix.ConnTest.html_response(200)
        end
      )

    assert %{role: :member} = Ash.reload!(context.membership, authorize?: false)
    Map.put(context, :page, page)
  end

  # Saving checks the copy twice, as the form is validated and again as the
  # huddl is created. The role goes after the second, before the create
  # itself is authorized.
  step "I lose my organizer role just as I schedule the huddl", context do
    session =
      after_huddl_read(
        context.session.view.pid,
        2,
        fn -> demote(context) end,
        fn -> click_button(context.session, "Schedule huddl") end
      )

    assert %{role: :member} = Ash.reload!(context.membership, authorize?: false)
    Map.put(context, :session, session)
  end

  step "I am told I cannot create huddlz for the group", context do
    assert_has(context.session, "*",
      text: "You don't have permission to create huddlz for this group",
      timeout: 1_000
    )

    context
  end

  step "I change the copy's title", context do
    Map.update!(context, :session, &fill_in(&1, "Title", with: "Pairing, round two"))
  end

  step "nothing from that huddl appears on the page", context do
    refute_shows_source(context.page, context)
  end

  step "I am told that huddl can no longer be copied", context do
    assert_has(context.session, "*", text: "That huddl can no longer be copied")
    context
  end

  step "I organize a group with a 45-minute huddl", context do
    owner = generate(user())
    group = generate(group(actor: owner, owner_id: owner.id, is_public: true))

    source =
      generate(
        huddl(
          title: "Quick study session",
          group_id: group.id,
          actor: owner,
          duration_minutes: 45
        )
      )

    Map.merge(context, %{
      owner: owner,
      group: group,
      source: source,
      conn: login(context.conn, owner)
    })
  end

  step "the copied duration is 45 minutes", context do
    assert_has(context.session, "select", label: "Duration", selected: "45 minutes")
    context
  end

  step "I visit that huddl and choose to copy it", context do
    session =
      context.conn
      |> visit(huddl_path(context))
      |> click_link("Copy huddl")

    Map.put(context, :session, session)
  end

  step "I visit that huddl", context do
    Map.put(context, :session, visit(context.conn, huddl_path(context)))
  end

  step "I copy it from the past huddlz on the organizer page", context do
    session =
      context.conn
      |> visit("/organize/#{context.group.slug}/huddlz?filter=past")
      |> within("#organize-huddl-#{context.source.id}", &click_link(&1, "Copy"))

    Map.put(context, :session, session)
  end

  step "I open the new huddl form for the other group copying that huddl", context do
    path = "/groups/#{context.other_group.slug}/huddlz/new?copy=#{context.source.id}"
    Map.put(context, :session, visit(context.conn, path))
  end

  # A browser can send the form any field, so these go straight to the form
  # rather than through its controls.
  step "my new huddl form is asked to copy that huddl", context do
    ask_form_to_copy(context, context.group)
  end

  step "the new huddl form for the other group is asked to copy that huddl", context do
    ask_form_to_copy(context, context.other_group)
  end

  step "I open the new huddl form", context do
    Map.put(context, :session, visit(context.conn, "/groups/#{context.group.slug}/huddlz/new"))
  end

  step "the open form's address is changed to copy that huddl", context do
    Phoenix.LiveViewTest.render_patch(
      context.session.view,
      "/groups/#{context.group.slug}/huddlz/new?copy=#{context.source.id}"
    )

    context
  end

  # What a browser sends after a reconnect: the fields of the form it was
  # showing, here an open copy of that huddl.
  step "my browser tries to put that huddl's copy back into it", context do
    source = context.source

    Phoenix.LiveViewTest.render_change(context.session.view, "recover", %{
      "copy" => source.id,
      "form" =>
        Map.merge(copy_request(context), %{
          "title" => source.title,
          "description" => source.description,
          "virtual_link" => source.virtual_link
        })
    })

    context
  end

  step "that form is submitted as a copy of that huddl", context do
    Phoenix.LiveViewTest.render_submit(context.session.view, "save", %{
      "form" => copy_request(context),
      "intent" => "publish"
    })

    context
  end

  step "nothing from that huddl appears in the form", context do
    refute_shows_source(Phoenix.LiveViewTest.render(context.session.view), context)
  end

  step "I see the new huddl form filled in from {string}", %{args: [title]} = context do
    source = context.source

    context.session
    |> assert_has("*", text: "Copied from “#{title}”")
    |> assert_has("input", label: "Title", value: title)
    |> assert_has("textarea", text: source.description)
    |> assert_has("input", label: "Start time", value: local_start(source))
    |> assert_has("input", label: "Online link", value: source.virtual_link)
    |> assert_has("input", label: "Max attendees", value: to_string(source.max_attendees))

    context
  end

  step "the date suggested is the next matching weekday", context do
    assert_suggested(context, CopySuggestion.date(context.source))
  end

  step "the date suggested is a week after that huddl", context do
    assert_suggested(context, Date.add(local_date(context.source), 7))
  end

  step "I schedule the huddl", context do
    Map.update!(context, :session, &click_button(&1, "Schedule huddl"))
  end

  step "I clear the description and capacity limit", context do
    session =
      context.session
      |> fill_in("Description", with: "")
      |> fill_in("Max attendees", with: "")

    Map.put(context, :session, session)
  end

  step "I clear the date and start time", context do
    session =
      context.session
      |> fill_in("Date", with: "", exact: false)
      |> fill_in("Start time", with: "", exact: false)

    %{context | session: session}
  end

  step "the new huddl has no description or capacity limit", context do
    [copy] = copies(context)
    assert is_nil(copy.description)
    assert is_nil(copy.max_attendees)
    context
  end

  # West of UTC, the start read as UTC lands hours before now, which is how
  # a huddl later today used to be refused.
  step "I set it to start an hour from now", context do
    starts_at =
      DateTime.utc_now()
      |> DateTime.add(1, :hour)
      |> DateTime.truncate(:second)
      |> Map.put(:second, 0)

    local = DateTime.shift_zone!(starts_at, context.source.time_zone)

    session =
      context.session
      |> fill_in("Date", with: Date.to_iso8601(DateTime.to_date(local)))
      |> fill_in("Start time", with: Calendar.strftime(local, "%H:%M"))

    Map.merge(context, %{session: session, chosen_start: starts_at})
  end

  step "the group has a new huddl starting an hour from now", context do
    [copy] = copies(context)
    assert DateTime.compare(copy.starts_at, context.chosen_start) == :eq
    Map.put(context, :copy, copy)
  end

  step "I leave the form without saving", context do
    Map.update!(context, :session, &click_link(&1, "Cancel"))
  end

  step "the group has a new upcoming {string}", %{args: [title]} = context do
    [copy] = copies(context)
    source = context.source

    assert copy.title == title
    assert Huddl.published?(copy)
    assert local_date(copy) == CopySuggestion.date(source)
    assert local_start(copy) == local_start(source)

    assert DateTime.diff(copy.ends_at, copy.starts_at) ==
             DateTime.diff(source.ends_at, source.starts_at)

    Map.put(context, :copy, copy)
  end

  step "the group has no new huddl", context do
    assert copies(context) == []
    context
  end

  step "the past huddl is unchanged", context do
    source = context.source
    reloaded = Ash.get!(Huddl, source.id, actor: context.owner, authorize?: false)

    for field <- [:title, :starts_at, :ends_at, :published_at, :cancelled_at, :group_location_id] do
      assert Map.get(reloaded, field) == Map.get(source, field), "#{field} changed"
    end

    context
  end

  step "the form shows a copy of the original's cover", context do
    assert_has(context.session, "*", text: "Changing it here leaves the original alone")

    {:ok, source} =
      Communities.get_huddl(context.source.id,
        actor: context.owner,
        load: [:current_image_url]
      )

    url = HuddlCoverImages.url(source.current_image_url)
    assert_has(context.session, "#huddl-cover-upload img[src='#{url}']")
    assert served_cover(URI.parse(url).path) == File.read!("test/fixtures/test_image.jpg")
    context
  end

  step "that huddl's group has a cover image", context do
    path = "/uploads/group_images/#{context.group.id}/cover.jpg"
    {:ok, ^path} = Local.put("test/fixtures/test_image.jpg", path, "image/jpeg")

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/group_images/#{context.group.id}")
    end)

    Communities.create_group_image!(
      %{
        filename: "cover.jpg",
        content_type: "image/jpeg",
        size_bytes: File.stat!("test/fixtures/test_image.jpg").size,
        storage_path: path,
        thumbnail_path: path,
        group_id: context.group.id
      },
      actor: context.owner
    )

    Map.put(context, :group_cover, path)
  end

  step "the form shows the group's cover", context do
    context.session
    |> assert_has("#huddl-cover-upload img[src='#{context.group_cover}']")
    |> assert_has("*", text: "Using the group's image")

    context
  end

  step "the new huddl shows the group's cover", context do
    [copy] = copies(context)

    assert %{display_image_url: url, current_image_url: nil} =
             Ash.load!(copy, [:display_image_url, :current_image_url], actor: context.owner)

    assert url == context.group_cover
    context
  end

  step "the cover preview comes from remote storage", context do
    url =
      "https://covers.storage.example.com/uploads/huddl_cover_images/#{context.source.id}/banner_thumb.jpg"

    assert_has(context.session, "#huddl-cover-upload img[src='#{url}']")
    context
  end

  step "I remove the copied cover", context do
    Map.update!(context, :session, &click_button(&1, "Remove"))
  end

  step "I replace the copied cover", context do
    session = upload(context.session, "Cover image", "test/fixtures/tall_red_blue.png")
    Phoenix.LiveViewTest.render_async(session.view, 5_000)
    session = assert_has(session, "*", text: "Image uploaded · ready to publish.", timeout: 5_000)
    html = Phoenix.LiveViewTest.render(session.view)

    [url] =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#huddl-cover-upload img")
      |> LazyHTML.attribute("src")

    image =
      Huddlz.Communities.HuddlCoverImage
      |> Ash.Query.filter(thumbnail_path == ^url)
      |> Ash.read_one!(authorize?: false)

    ExUnit.Callbacks.on_exit(fn ->
      Local.delete(image.storage_path)
      Local.delete(image.thumbnail_path)
    end)

    expected_cover = served_cover(url, context.conn)
    Map.merge(context, %{session: session, replacement_cover: expected_cover})
  end

  step "I replace the copied cover with a file that cannot be read", context do
    session = upload(context.session, "Cover image", "test/fixtures/corrupt_image.jpg")
    Phoenix.LiveViewTest.render_async(session.view, 5_000)
    Map.put(context, :session, session)
  end

  step "the form shows an error beside the copied cover", context do
    %{current_image_url: url} =
      Ash.load!(context.source, :current_image_url, actor: context.owner)

    context.session
    |> assert_has("#huddl-cover-upload .cover-slot-error")
    |> assert_has("#huddl-cover-upload img[src='#{HuddlCoverImages.url(url)}']")

    context
  end

  step "the new huddl shows my replacement cover", context do
    [copy] = copies(context)

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/huddl_cover_images/#{copy.id}")
    end)

    {:ok, copy} = Communities.get_huddl(copy.id, actor: context.owner, load: [:current_image_url])

    assert served_cover(copy.current_image_url) == context.replacement_cover,
           "The saved huddl should display the uploaded replacement cover"

    context
  end

  step "the new huddl has its own copy of the cover image", context do
    [copy] = copies(context)

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/huddl_cover_images/#{copy.id}")
    end)

    assert_cover_available(copy.id, context.owner)
    Map.put(context, :copy, copy)
  end

  step "I remove the saved copy's cover", context do
    session =
      context.conn
      |> visit("/groups/#{context.group.slug}/huddlz/#{context.copy.id}/edit")
      |> click_button("Remove")
      |> assert_has("*", text: "Image removed")

    {:ok, copy} =
      Communities.get_huddl(context.copy.id, actor: context.owner, load: [:current_image_url])

    assert is_nil(copy.current_image_url)
    Map.put(context, :session, session)
  end

  step "the original cover is still available", context do
    assert_cover_available(context.source.id, context.owner)
    context
  end

  defp assert_cover_available(id, actor) do
    {:ok, huddl} = Communities.get_huddl(id, actor: actor, load: [:current_image_url])
    assert is_binary(huddl.current_image_url)

    assert served_cover(huddl.current_image_url) == File.read!("test/fixtures/test_image.jpg")
  end

  defp served_cover(url, conn \\ Phoenix.ConnTest.build_conn()) do
    conn
    |> Phoenix.ConnTest.dispatch(HuddlzWeb.Endpoint, :get, url, nil)
    |> Phoenix.ConnTest.response(200)
  end

  step "the new huddl has no cover image", context do
    [copy] = copies(context)

    assert {:error, %Ash.Error.Invalid{}} =
             Communities.get_current_huddl_cover_image(copy.id, authorize?: false)

    context
  end

  step "I am told the original's location was removed and to choose one", context do
    address = context.source.physical_location

    context.session
    |> assert_has("*", text: "#{address} was removed from the address book; choose a location")
    |> refute_has("*", text: "is required for in-person and hybrid huddlz")

    context
  end

  step "the new huddl form is not set to repeat", context do
    refute_has(context.session, "label", text: "Frequency")
    context
  end

  step "I am told the copy is a one-off from a weekly series", context do
    date = Calendar.strftime(local_date(context.source), "%b %-d")

    assert_has(
      context.session,
      "*",
      text: "Copied as a one-off. The #{date} huddl was part of a weekly series."
    )

    context
  end

  step "I cannot copy it", context do
    refute_has(context.session, "a", text: "Copy huddl")
    context
  end

  step "the new huddl form is empty", context do
    context.session
    |> refute_has("*", text: "Copied from")
    |> refute_has("input", label: "Title", value: context.source.title)

    context
  end

  defp refute_shows_source(page, context) do
    # A deleted huddl is remembered as it was set up.
    source =
      Ash.get!(Huddl, context.source.id, authorize?: false, not_found_error?: false) ||
        context.source

    for field <- [:virtual_link, :title, :description] do
      shown =
        source |> Map.fetch!(field) |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

      refute page =~ shown, "the form shows that huddl's #{field}"
    end

    context
  end

  defp demote(context) do
    Communities.change_member_role!(context.membership, :member, actor: context.owner)
  end

  # Runs `change` once, in `pid`, right after the `nth` time `fun` has it read
  # a huddl.
  defp after_huddl_read(pid, nth, change, fun) do
    reads = :atomics.new(1, [])
    handler = "copy-huddl-role-change-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:huddlz, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == pid and is_binary(metadata[:query]) and
             metadata.query =~ ~s(FROM "huddlz") and
             :atomics.add_get(reads, 1, 1) == nth do
          change.()
        end
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end
  end

  defp ask_form_to_copy(context, group) do
    session = visit(context.conn, "/groups/#{group.slug}/huddlz/new")

    Phoenix.LiveViewTest.render_change(session.view, "validate", %{
      "form" => copy_request(context)
    })

    Map.put(context, :session, session)
  end

  defp copy_request(context) do
    %{
      "copied_from_id" => context.source.id,
      "copy_cover" => "true",
      "event_type" => "virtual",
      "date" => Date.to_iso8601(Date.add(eastern_today(), 12)),
      "start_time" => "18:30",
      "duration_minutes" => "60"
    }
  end

  defp huddl_path(context), do: "/groups/#{context.group.slug}/huddlz/#{context.source.id}"

  defp assert_suggested(context, date) do
    context.session
    |> assert_has("input", label: "Date", value: Date.to_iso8601(date))
    |> assert_has("*", text: "Suggested: the next #{Calendar.strftime(date, "%A")}.")

    context
  end

  defp copies(context) do
    %{source: source, group: group, owner: owner} = context

    Huddl
    |> Ash.Query.filter(group_id == ^group.id and id != ^source.id)
    |> Ash.read!(actor: owner, authorize?: false)
    |> Enum.reject(&(&1.huddl_template_id && &1.huddl_template_id == source.huddl_template_id))
  end

  defp local_date(huddl),
    do: huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> DateTime.to_date()

  defp local_start(huddl) do
    huddl.starts_at
    |> DateTime.shift_zone!(huddl.time_zone)
    |> Calendar.strftime("%H:%M:%S")
  end
end
