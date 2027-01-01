defmodule BrowserLocationKeyboardSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.MoxHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [type: 3, press: 3, evaluate: 3]

  step "I have opened my profile in a browser", context do
    member = generate(user(role: :user, display_name: "Browser Member"))

    many =
      for n <- 1..10,
          do: %{
            place_id: "s#{n}",
            display_text: "San City #{n}",
            main_text: "San City #{n}",
            secondary_text: "USA"
          }

    stub_places_autocomplete(%{"saint" => [:saint_augustine], "san" => many})
    stub_place_details(:defaults)

    conn =
      context.conn
      |> sign_in(member)
      |> visit("/profile")
      |> assert_has(".phx-connected")
      |> assert_has("h1", text: "Profile")
      |> evaluate(
        """
        (() => {
          window.observedSubmissions = 0;
          document.addEventListener('submit', () => window.observedSubmissions++, true);
          return true;
        })()
        """,
        fn installed -> assert installed end
      )

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/profile_pictures/#{member.id}")
    end)

    Map.put(context, :conn, conn)
  end

  step "I type {string} into my home location", %{args: [query]} = context do
    conn = context.conn |> type("#profile-location-input", query) |> assert_has("[role='option']")
    Map.put(context, :conn, conn)
  end

  step "I highlight the first home location suggestion", context do
    conn =
      context.conn
      |> press("#profile-location-input", "ArrowDown")
      |> assert_has("#profile-location[data-has-highlight='true']")

    Map.put(context, :conn, conn)
  end

  step "I press the down arrow {int} times in quick succession", %{args: [times]} = context do
    conn =
      Enum.reduce(1..times, context.conn, fn _press, conn ->
        press(conn, "#profile-location-input", "ArrowDown")
      end)

    Map.put(context, :conn, conn)
  end

  step "{string} is the highlighted suggestion, and I can see it", %{args: [place]} = context do
    conn =
      context.conn
      |> assert_has("#profile-location-listbox .is-active", text: place)
      |> evaluate(
        """
        (() => {
          const option = document.activeElement.getAttribute('aria-activedescendant');
          const row = document.getElementById(option)?.getBoundingClientRect();
          const list = document.getElementById('profile-location-listbox').getBoundingClientRect();
          return [document.getElementById(option)?.innerText, row?.top >= list.top && row?.bottom <= list.bottom];
        })()
        """,
        fn [spoken, seen?] ->
          assert spoken =~ place
          assert seen?
        end
      )

    Map.put(context, :conn, conn)
  end

  step "I select the highlighted home location with Enter", context do
    Map.put(context, :conn, press(context.conn, "#profile-location-input", "Enter"))
  end

  step "my home location is {string}", %{args: [location]} = context do
    context.conn
    |> assert_has("[data-testid='location-selected']", text: location)
    |> assert_has("[role='alert']", text: "Home location saved.")

    context
  end

  step "Enter did not submit a form", context do
    evaluate(context.conn, "window.observedSubmissions", fn count -> assert count == 0 end)
    context
  end
end
