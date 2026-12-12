defmodule BrowserCopyHuddlSteps do
  use Cucumber.StepDefinition
  use Fluffy.Assert

  import Ecto.Query, only: [from: 2]
  import Fluffy, except: [step: 3]
  import Fluffy.Locator
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.MoxHelpers

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Storage.Local

  step "I opened a copied huddl on my phone", %{session: session} do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, actor: owner))

    session
    |> sign_in(owner)
    |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
    |> assert_has(copied_from())

    :ok
  end

  step "I opened a copy of an online huddl as one of its group's organizers",
       %{session: session} do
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

    session
    |> sign_in(organizer)
    |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
    |> assert_has(copied_from())
    |> assert(value(by_label("Title", exact: true), huddl.title))

    %{owner: owner, membership: membership, source: huddl}
  end

  step "I opened a copy of an in-person huddl as one of its group's organizers",
       %{session: session} do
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

    session
    |> sign_in(organizer)
    |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
    |> assert_has(copied_from())
    |> assert(value(by_label("Title", exact: true), huddl.title))

    %{owner: owner, source: huddl}
  end

  step "I opened a copy of a huddl with a cover", %{session: session} do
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

    session
    |> sign_in(owner)
    |> visit("/groups/#{group.slug}/huddlz/new?copy=#{source.id}")
    |> assert_has(remove_cover())

    %{owner: owner, source: source}
  end

  step "I remove the copied cover", %{session: session} do
    session
    |> click(remove_cover())
    |> refute_has(remove_cover())

    :ok
  end

  step "the form has no cover", %{session: session} do
    assert_has(session, by_text("Drop a 16:9 image"))
    :ok
  end

  step "I save my huddl draft", %{session: session} = context do
    session
    |> click(by_role(:button, "Save as draft"))
    |> assert_has(by_text("Draft saved."))

    draft =
      Huddlz.Repo.one!(
        from h in Huddl, where: h.group_id == ^context.source.group_id and is_nil(h.published_at)
      )

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/huddl_cover_images/#{draft.id}")
    end)

    %{draft: draft}
  end

  step "my saved draft has no cover", context do
    assert [] = Communities.list_huddl_cover_images!(context.draft.id, actor: context.owner)
    :ok
  end

  step "I upload a new huddl cover", %{session: session} = context do
    session
    |> set_input_files(
      by_css("#huddl-cover-upload input[type=file]"),
      "test/fixtures/tall_red_blue.png"
    )
    |> click(by_role(:button, "Use photo"))
    |> assert_has(by_text("Image uploaded · ready to publish."))

    pending =
      Huddlz.Repo.one!(
        from image in Communities.HuddlCoverImage,
          where: is_nil(image.huddl_id) and image.uploaded_by_id == ^context.owner.id
      )

    ExUnit.Callbacks.on_exit(fn ->
      for path <- [pending.storage_path, pending.thumbnail_path],
          do: Local.delete(path)
    end)

    :ok
  end

  step "I am asked to choose my cover file again", %{session: session} do
    assert_has(session, by_text("Choose your cover file again"))
    :ok
  end

  step "I make the copy repeat monthly until next year", %{session: session} do
    date = Date.utc_today() |> Date.add(365) |> Date.to_iso8601()

    session
    |> press(by_role(:switch, "Recurring huddl", exact: true), "Space")
    |> select_option(by_label("Frequency", exact: true), %{label: "Monthly"})
    |> fill_and_blur(by_label("Repeat until", exact: true), date)

    %{repeat_until: date}
  end

  step "the form still repeats monthly until my chosen date", %{session: session} = context do
    session
    |> assert(value(by_label("Repeat until", exact: true), context.repeat_until))
    |> assert(value(by_label("Frequency", exact: true), "monthly"))

    :ok
  end

  step "the form still shows the copied cover", %{session: session} do
    assert_has(session, by_text("Changing it here leaves the original alone."))
    :ok
  end

  step "I retitle the copy {string}", %{args: [title], session: session} do
    fill_and_blur(session, by_label("Title", exact: true), title)
    :ok
  end

  step "I start adding a new address", %{session: session} do
    session
    |> click(add_new_address())
    |> assert_has(address_sheet())

    :ok
  end

  step "I start adding a new address and cancel", %{session: session} do
    session
    |> click(add_new_address())
    |> assert_has(address_sheet())
    |> click(by_role(address_sheet(), :link, "Cancel"))
    |> refute_has(address_sheet())

    :ok
  end

  step "I choose Saint Augustine for a new address", %{session: session} do
    choose_saint_augustine(session)
    :ok
  end

  step "I add a new address in Saint Augustine", %{session: session} do
    session
    |> choose_saint_augustine()
    |> press(save_address(), "Enter")
    |> refute_has(address_sheet())

    :ok
  end

  defp choose_saint_augustine(session) do
    search = by_label("Search for an address", exact: true)

    session
    |> click(add_new_address())
    |> fill(search, "saint")
    |> assert_has(by_role(:option))
    |> press(search, "ArrowDown")
    |> assert(attribute(by_css("#modal-address-autocomplete"), "data-has-highlight", "true"))
    |> press(search, "Enter")
    |> assert(enabled(save_address()))
  end

  step "I name it {string} with directions {string}",
       %{args: [name, address], session: session} do
    session
    |> fill_and_blur(by_label(address_sheet(), "Location name (optional)", exact: true), name)
    |> fill_and_blur(by_label(address_sheet(), "Address", exact: true), address)

    %{location_name: name, directions: address}
  end

  step "the address sheet still has my name and directions", %{session: session} = context do
    session
    |> assert(
      value(
        by_label(address_sheet(), "Location name (optional)", exact: true),
        context.location_name
      )
    )
    |> assert(value(by_label(address_sheet(), "Address", exact: true), context.directions))

    :ok
  end

  step "I must choose the place again before I can save the address", %{session: session} do
    assert(session, disabled(save_address()))
    :ok
  end

  step "I cancel the new address", %{session: session} do
    click(session, by_role(address_sheet(), :link, "Cancel"))
    :ok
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
    :ok
  end

  step "the owner removes the Saint Augustine address", context do
    Ash.destroy!(saint_augustine_address(context), actor: context.owner)
    :ok
  end

  defp saint_augustine_address(context) do
    locations = Communities.list_group_locations!(context.source.group_id, actor: context.owner)
    Enum.find(locations, &String.contains?(&1.address, "Saint Augustine"))
  end

  step "I try to save this draft without choosing a venue", %{session: session} do
    session
    |> click(by_role(:button, "Save as draft"))
    |> assert_has(
      by_text(by_css("#saved-location-picker"), "is required for in-person and hybrid huddlz")
    )

    :ok
  end

  step "the group has no draft titled {string}", %{args: [title]} = context do
    refute Huddlz.Repo.get_by(Huddl, group_id: context.source.group_id, title: title)
    :ok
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

  step "I must choose a physical location again", %{session: session} do
    session
    |> refute_has(by_test_id("saved-location-display"))
    |> assert_has(by_label("Physical Location", exact: true))

    :ok
  end

  step "the copy meets in Saint Augustine", %{session: session} do
    assert_has(session, by_text(by_test_id("saved-location-display"), "Saint Augustine"))
    :ok
  end

  step "the form is still a copy titled {string}", %{args: [title], session: session} do
    session
    |> assert_has(copied_from())
    |> assert(value(title(), title))

    :ok
  end

  step "I lose my organizer role", context do
    Communities.change_member_role!(context.membership, :member, actor: context.owner)
    :ok
  end

  step "that huddl is deleted", context do
    Ash.destroy!(context.source, authorize?: false)
    :ok
  end

  # Typing leaves keyboard focus in the title while the form is validated.
  step "I type one more character into the title", %{session: session} do
    Fluffy.Playwright.press_sequentially(session, title(), "!")
    :ok
  end

  # Each character is its own change; the later ones are on their way before
  # the page has answered the first.
  step "I type several characters into the title in quick succession", %{session: session} do
    Fluffy.Playwright.press_sequentially(session, title(), "!!!")
    :ok
  end

  # One browser task makes the change and clicks the button, so the save is
  # on its way before the page has answered the change.
  step "I change the title and save a draft before the page answers", %{session: session} do
    Fluffy.Playwright.evaluate(session, title(), """
    title => {
      title.focus();
      title.value += '!';
      title.dispatchEvent(new Event('input', {bubbles: true}));
      document.getElementById('save-huddl-draft').click();
    }
    """)

    :ok
  end

  step "I type into the title and press Tab", %{session: session} do
    session
    |> Fluffy.Playwright.press_sequentially(title(), "!")
    |> press(title(), "Tab")

    :ok
  end

  # The page shows itself as connected only once LiveView has mounted it
  # again, so both steps wait on the page, not on the socket.
  @connected "document.querySelector('[data-phx-main]').classList.contains('phx-connected')"

  step "my browser loses its connection", %{session: session} do
    Fluffy.Playwright.evaluate(session, "window.liveSocket.disconnect()")
    assert_browser(session, "!#{@connected}")
    :ok
  end

  step "my browser reconnects", %{session: session} do
    Fluffy.Playwright.evaluate(session, "window.liveSocket.connect()")
    assert_browser(session, @connected)
    :ok
  end

  step "I am told that huddl can no longer be copied", %{session: session} do
    assert_has(session, by_text("That huddl can no longer be copied"))
    :ok
  end

  step "I am told I cannot create huddlz for the group", %{session: session} do
    assert_has(session, by_text("You don't have permission to create huddlz for this group"))
    :ok
  end

  step "I am on the group's new huddl page without a copy", %{session: session} do
    assert(
      session,
      page_url(&(String.ends_with?(&1.path, "/huddlz/new") and &1.query in [nil, ""]))
    )

    :ok
  end

  step "the form is still a copy holding what I typed", %{session: session} = context do
    session
    |> assert_has(copied_from())
    |> assert(value(title(), "!" <> context.source.title))

    :ok
  end

  step "the form is no longer a copy", %{session: session} do
    refute_has(session, copied_from())
    :ok
  end

  step "no field of the form holds anything from that huddl", %{session: session} = context do
    %{title: title, description: description, virtual_link: link} = context.source
    copied = Enum.reject([title, description, link], &is_nil/1)

    session
    |> refute_has(by_css("#copy-notice"))
    |> assert(value(title(), ""))
    |> Fluffy.Playwright.wait_for_function(
      by_css("#huddl-form"),
      """
      (form, copied) => [...form.elements].every(field =>
        copied.every(text => !String(field.value || '').includes(text)))
      """,
      copied,
      timeout: 5_000
    )

    :ok
  end

  step "the group has no draft", _context do
    # The save was sent before the page left; give it time to have been handled.
    # The copied huddl is gone, so any huddl at all would be that draft.
    for _attempt <- 1..5 do
      assert Huddlz.Repo.aggregate(Huddl, :count) == 0
      Process.sleep(100)
    end

    :ok
  end

  step "keyboard focus is not put in the title", %{session: session} do
    refute(session, focused(title()))
    :ok
  end

  step "I review the copied description", %{session: session} do
    Fluffy.Playwright.evaluate(
      session,
      by_label("Description", exact: true),
      "field => field.scrollIntoView({block: 'center'})"
    )

    :ok
  end

  step "I can reach Schedule huddl and Save as draft without scrolling", %{session: session} do
    assert_browser(session, """
    (() => ['publish-huddl', 'save-huddl-draft'].every(id => {
      const button = document.getElementById(id);
      const rect = button.getBoundingClientRect();
      return rect.top >= 0 && rect.bottom <= innerHeight && rect.left >= 0 &&
        rect.right <= innerWidth && rect.height >= 44 &&
        button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
    }))()
    """)

    :ok
  end

  defp copied_from, do: by_role(:heading, "Copied from", level: 2)
  defp remove_cover, do: by_role(:button, "Remove")
  # A copy's fields are found by name: their ids name the huddl copied.
  defp title, do: by_css("input[name='form[title]']")
  defp add_new_address, do: by_role(:link, "Add new address")
  defp address_sheet, do: by_css("#new-location-form")
  defp save_address, do: by_role(address_sheet(), :button, "Save address")
end
