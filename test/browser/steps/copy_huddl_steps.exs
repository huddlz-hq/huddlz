defmodule BrowserCopyHuddlSteps do
  use Cucumber.StepDefinition

  import Ecto.Query, only: [from: 2]
  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.MoxHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3, press: 3, type: 3]

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Storage.Local

  # A copy's fields are found by name: their ids name the huddl copied.
  @title "input[name='form[title]']"

  step "I opened a copied huddl on my phone", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, actor: owner))

    conn =
      context.conn
      |> sign_in(owner)
      |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
      |> assert_has(".phx-connected")
      |> assert_has("h2", text: "Copied from")

    Map.put(context, :conn, conn)
  end

  step "I opened a copy of an online huddl as one of its group's organizers", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    organizer = generate(user(role: :user))

    membership =
      generate(
        group_member(group_id: group.id, user_id: organizer.id, role: "organizer", actor: owner)
      )

    huddl =
      generate(
        huddl(
          title: "Remote pairing hour",
          description: "Bring whatever you are stuck on and pair with someone on it.",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/remote-pairing"
        )
      )

    conn =
      context.conn
      |> sign_in(organizer)
      |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
      |> assert_has(".phx-connected")
      |> assert_has("h2", text: "Copied from")
      |> assert_has("input", label: "Title", value: huddl.title)

    Map.merge(context, %{conn: conn, owner: owner, membership: membership, source: huddl})
  end

  step "I opened a copy of an in-person huddl as one of its group's organizers", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    organizer = generate(user(role: :user))

    generate(
      group_member(group_id: group.id, user_id: organizer.id, role: "organizer", actor: owner)
    )

    huddl =
      generate(
        huddl(
          title: "Remote pairing hour",
          description: "Bring whatever you are stuck on and pair with someone on it.",
          group_id: group.id,
          actor: owner
        )
      )

    stub_places_autocomplete(%{"saint" => [:saint_augustine]})
    stub_place_details(:defaults)

    conn =
      context.conn
      |> sign_in(organizer)
      |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
      |> assert_has(".phx-connected")
      |> assert_has("h2", text: "Copied from")
      |> assert_has("input", label: "Title", value: huddl.title)

    Map.merge(context, %{conn: conn, owner: owner, source: huddl})
  end

  step "I opened a copy of a huddl with a cover", context do
    owner = generate(user())
    group = generate(group(actor: owner, owner_id: owner.id))
    source = generate(huddl(actor: owner, group_id: group.id))
    path = "/uploads/huddl_cover_images/#{source.id}/banner.jpg"
    file = Path.join("priv/static", path)
    File.mkdir_p!(Path.dirname(file))
    File.cp!("test/fixtures/test_image.jpg", file)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(Path.dirname(file)) end)

    Communities.create_huddl_cover_image!(
      %{
        huddl_id: source.id,
        filename: "banner.jpg",
        content_type: "image/jpeg",
        size_bytes: File.stat!(file).size,
        storage_path: path,
        thumbnail_path: path
      },
      actor: owner
    )

    conn =
      context.conn
      |> sign_in(owner)
      |> visit("/groups/#{group.slug}/huddlz/new?copy=#{source.id}")
      |> assert_has(".phx-connected")
      |> assert_has("button", text: "Remove")

    Map.merge(context, %{conn: conn, owner: owner, source: source})
  end

  step "I remove the copied cover", context do
    Map.update!(
      context,
      :conn,
      &(click_button(&1, "Remove") |> refute_has("button", text: "Remove"))
    )
  end

  step "the form has no cover", context do
    Map.update!(context, :conn, &assert_has(&1, "label", text: "Drop a 16:9 image"))
  end

  step "I save my huddl draft", context do
    conn = context.conn |> click_button("Save as draft") |> assert_has("*", text: "Draft saved.")

    draft =
      Huddlz.Repo.one!(
        from h in Huddl, where: h.group_id == ^context.source.group_id and is_nil(h.published_at)
      )

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/huddl_cover_images/#{draft.id}")
    end)

    Map.merge(context, %{conn: conn, draft: draft})
  end

  step "my saved draft has no cover", context do
    assert [] = Communities.list_huddl_cover_images!(context.draft.id, actor: context.owner)
    context
  end

  step "I upload a new huddl cover", context do
    assert {:ok, _} =
             PlaywrightEx.Frame.set_input_files(context.conn.frame_id,
               selector: "#huddl-cover-upload input[type=file]",
               timeout: 5_000,
               local_paths: [Path.expand("test/fixtures/tall_red_blue.png")]
             )

    conn =
      context.conn
      |> click_button("Use photo")
      |> assert_has("p", text: "Image uploaded · ready to publish.")

    pending =
      Huddlz.Repo.one!(
        from image in Communities.HuddlCoverImage,
          where: is_nil(image.huddl_id) and image.uploaded_by_id == ^context.owner.id
      )

    ExUnit.Callbacks.on_exit(fn ->
      for path <- [pending.storage_path, pending.thumbnail_path],
          do: Local.delete(path)
    end)

    Map.put(context, :conn, conn)
  end

  step "I am asked to choose my cover file again", context do
    Map.update!(context, :conn, &assert_has(&1, "*", text: "Choose your cover file again"))
  end

  step "I make the copy repeat monthly until next year", context do
    date = Date.utc_today() |> Date.add(365) |> Date.to_iso8601()

    conn =
      context.conn
      |> press("input[role=switch][name='form[is_recurring]']", "Space")
      |> select("Frequency", option: "Monthly")
      |> fill_in("Repeat until", with: date)

    Map.merge(context, %{conn: conn, repeat_until: date})
  end

  step "the form still repeats monthly until my chosen date", context do
    context.conn
    |> assert_has("input", label: "Repeat until", value: context.repeat_until)
    |> assert_browser(
      "document.querySelector('select[name=\"form[frequency]\"]').value === 'monthly'"
    )

    context
  end

  step "the form still shows the copied cover", context do
    Map.update!(
      context,
      :conn,
      &assert_has(&1, "p", text: "Changing it here leaves the original alone.")
    )
  end

  step "I retitle the copy {string}", %{args: [title]} = context do
    Map.update!(context, :conn, &fill_in(&1, "Title", with: title))
  end

  step "I start adding a new address", context do
    conn =
      context.conn
      |> click_link("Add new address")
      |> assert_has("#new-location-form")

    Map.put(context, :conn, conn)
  end

  step "I start adding a new address and cancel", context do
    conn =
      context.conn
      |> click_link("Add new address")
      |> assert_has("#new-location-form")
      |> within("#new-location-form", &click_link(&1, "Cancel"))
      |> refute_has("#new-location-form")

    Map.put(context, :conn, conn)
  end

  step "I choose Saint Augustine for a new address", context do
    Map.update!(context, :conn, &choose_saint_augustine/1)
  end

  step "I add a new address in Saint Augustine", context do
    conn =
      context.conn
      |> choose_saint_augustine()
      |> press("#new-location-form button[type=submit]", "Enter")
      |> refute_has("#new-location-form")

    Map.put(context, :conn, conn)
  end

  defp choose_saint_augustine(conn) do
    conn
    |> click_link("Add new address")
    |> fill_in("Search for an address", with: "saint")
    |> assert_has("[role='option']")
    |> press("#modal-address-autocomplete-input", "ArrowDown")
    |> assert_has("#modal-address-autocomplete[data-has-highlight='true']")
    |> press("#modal-address-autocomplete-input", "Enter")
    |> assert_has("#new-location-form button[type=submit]:not([disabled])")
  end

  step "I name it {string} with directions {string}", %{args: [name, address]} = context do
    conn =
      context.conn
      |> fill_in("Location name (optional)", with: name)
      |> fill_in("Address", with: address, exact: true)

    Map.merge(context, %{conn: conn, location_name: name, directions: address})
  end

  step "the address sheet still has my name and directions", context do
    context.conn
    |> assert_has("input", label: "Location name (optional)", value: context.location_name)
    |> assert_browser(
      "document.querySelector('textarea[name=location_address]').value === #{Jason.encode!(context.directions)}"
    )

    context
  end

  step "I must choose the place again before I can save the address", context do
    Map.update!(context, :conn, &assert_has(&1, "button:disabled", text: "Save address"))
  end

  step "I cancel the new address", context do
    Map.update!(
      context,
      :conn,
      &within(&1, "#new-location-form", fn form -> click_link(form, "Cancel") end)
    )
  end

  step "the owner removes that address as my form reopens", context do
    address = saint_augustine_address(context)
    handler = make_ref()

    :ok =
      :telemetry.attach(
        handler,
        [:phoenix, :live_view, :handle_params, :stop],
        &__MODULE__.remove_address_on_remount/4,
        {handler, address, context.owner}
      )

    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(handler) end)
    context
  end

  step "the owner removes the Saint Augustine address", context do
    Ash.destroy!(saint_augustine_address(context), actor: context.owner)
    context
  end

  defp saint_augustine_address(context) do
    locations = Communities.list_group_locations!(context.source.group_id, actor: context.owner)
    Enum.find(locations, &String.contains?(&1.address, "Saint Augustine"))
  end

  step "I try to save this draft without choosing a venue", context do
    conn =
      context.conn
      |> click_button("Save as draft")
      |> assert_has("#saved-location-picker", text: "is required for in-person and hybrid huddlz")

    Map.put(context, :conn, conn)
  end

  step "the group has no draft titled {string}", %{args: [title]} = context do
    refute Huddlz.Repo.get_by(Huddl, group_id: context.source.group_id, title: title)
    context
  end

  def remove_address_on_remount(
        _name,
        _measurements,
        %{socket: %{view: HuddlzWeb.HuddlLive.New}},
        {handler, address, owner}
      ) do
    :telemetry.detach(handler)
    Ash.destroy!(address, actor: owner)
  end

  def remove_address_on_remount(_, _, _, _), do: :ok

  step "I must choose a physical location again", context do
    context.conn
    |> refute_has("[data-testid='saved-location-display']")
    |> assert_has("input", label: "Physical Location")

    context
  end

  step "the copy meets in Saint Augustine", context do
    Map.update!(
      context,
      :conn,
      &assert_has(&1, "[data-testid='saved-location-display']", text: "Saint Augustine")
    )
  end

  step "the form is still a copy titled {string}", %{args: [title]} = context do
    conn = assert_has(context.conn, "h2", text: "Copied from")

    assert_browser(conn, """
    document.querySelector('form[phx-submit="save"]').elements['form[title]'].value ===
      #{Jason.encode!(title)}
    """)

    context
  end

  step "I lose my organizer role", context do
    Communities.change_member_role!(context.membership, :member, actor: context.owner)
    context
  end

  step "that huddl is deleted", context do
    Ash.destroy!(context.source, authorize?: false)
    context
  end

  # Typing leaves keyboard focus in the title while the form is validated.
  step "I type one more character into the title", context do
    conn = type(context.conn, @title, "!")
    Map.put(context, :conn, conn)
  end

  # Each character is its own change; the later ones are on their way before
  # the page has answered the first.
  step "I type several characters into the title in quick succession", context do
    Map.put(context, :conn, type(context.conn, @title, "!!!"))
  end

  # One browser task makes the change and clicks the button, so the save is
  # on its way before the page has answered the change.
  step "I change the title and save a draft before the page answers", context do
    evaluate(
      context.conn,
      """
      (() => {
        const title = document.querySelector("input[name='form[title]']");
        title.focus();
        title.value += '!';
        title.dispatchEvent(new Event('input', {bubbles: true}));
        document.getElementById('save-huddl-draft').click();
      })()
      """,
      fn _ -> :ok end
    )

    context
  end

  step "I type into the title and press Tab", context do
    conn =
      context.conn
      |> type(@title, "!")
      |> press(@title, "Tab")

    Map.put(context, :conn, conn)
  end

  # The page shows itself as connected only once LiveView has mounted it
  # again, so both steps wait on the page, not on the socket.
  @connected "document.querySelector('[data-phx-main]').classList.contains('phx-connected')"

  step "my browser loses its connection", context do
    evaluate(context.conn, "window.liveSocket.disconnect()", fn _ -> :ok end)
    assert_browser(context.conn, "!#{@connected}")
    context
  end

  step "my browser reconnects", context do
    evaluate(context.conn, "window.liveSocket.connect()", fn _ -> :ok end)
    assert_browser(context.conn, @connected)
    context
  end

  step "I am told that huddl can no longer be copied", context do
    Map.update!(context, :conn, &assert_has(&1, "*", text: "That huddl can no longer be copied"))
  end

  step "I am told I cannot create huddlz for the group", context do
    Map.update!(
      context,
      :conn,
      &assert_has(&1, "*", text: "You don't have permission to create huddlz for this group")
    )
  end

  step "I am on the group's new huddl page without a copy", context do
    assert_browser(
      context.conn,
      "location.pathname.endsWith('/huddlz/new') && location.search === ''"
    )

    context
  end

  step "the form is still a copy holding what I typed", context do
    conn = assert_has(context.conn, "h2", text: "Copied from")

    assert_browser(conn, """
    document.querySelector('form[phx-submit="save"]').elements['form[title]'].value ===
      #{Jason.encode!("!" <> context.source.title)}
    """)

    context
  end

  step "the form is no longer a copy", context do
    Map.update!(context, :conn, &refute_has(&1, "h2", text: "Copied from"))
  end

  step "no field of the form holds anything from that huddl", context do
    %{title: title, description: description, virtual_link: link} = context.source
    copied = Enum.reject([title, description, link], &is_nil/1)

    assert_browser(context.conn, """
    (() => {
      const form = document.querySelector('form[phx-submit="save"]');
      const copied = #{Jason.encode!(copied)};
      return !document.getElementById('copy-notice') &&
        form.elements['form[title]'].value === '' &&
        [...form.elements].every(field =>
          copied.every(text => !String(field.value || '').includes(text)));
    })()
    """)

    context
  end

  step "the group has no draft", context do
    # The save was sent before the page left; give it time to have been handled.
    # The copied huddl is gone, so any huddl at all would be that draft.
    for _attempt <- 1..5 do
      assert Huddlz.Repo.aggregate(Huddl, :count) == 0
      Process.sleep(100)
    end

    context
  end

  step "keyboard focus is not put in the title", context do
    assert_browser(context.conn, "document.activeElement.name !== 'form[title]'")
    context
  end

  step "I review the copied description", context do
    PhoenixTest.Playwright.evaluate(
      context.conn,
      "document.getElementsByName('form[description]')[0].scrollIntoView({block: 'center'})",
      fn _ -> :ok end
    )

    context
  end

  step "I can reach Schedule huddl and Save as draft without scrolling", context do
    assert_browser(context.conn, """
    (() => ['publish-huddl', 'save-huddl-draft'].every(id => {
      const button = document.getElementById(id);
      const rect = button.getBoundingClientRect();
      return rect.top >= 0 && rect.bottom <= innerHeight && rect.left >= 0 &&
        rect.right <= innerWidth && rect.height >= 44 &&
        button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
    }))()
    """)

    context
  end
end
