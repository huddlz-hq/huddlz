defmodule BrowserDiscoverPlaceSteps do
  use Cucumber.StepDefinition

  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.MoxHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [type: 3]

  step "I have opened Discover in a narrow browser", context do
    stub_places_autocomplete(%{"saint" => [:saint_augustine]})
    stub_place_details(:defaults)

    conn =
      context.conn
      |> visit("/discover")
      |> assert_has(".phx-connected")
      |> assert_has("h1", text: "Browse huddlz")

    Map.put(context, :conn, conn)
  end

  step "I type {string} as the place to look near", %{args: [query]} = context do
    Map.put(context, :conn, type(context.conn, "#location-autocomplete-input", query))
  end

  # A browser's click scrolls its target into view first, so it also reaches a
  # place nobody can see. The place has to be on top where it is drawn.
  step "I tap the matching place {string}", %{args: [place]} = context do
    conn =
      context.conn
      |> assert_has("[role='option']", text: place)
      |> assert_browser("""
      (() => {
        const option = document.querySelector("[role='option']");
        const rect = option.getBoundingClientRect();
        return option.contains(document.elementFromPoint(
          rect.left + rect.width / 2, rect.top + rect.height / 2
        ));
      })()
      """)
      |> click_button("[role='option']", place)

    Map.put(context, :conn, conn)
  end

  step "Discover looks near {string}", %{args: [place]} = context do
    conn = assert_has(context.conn, "[data-testid='location-display'][value='#{place}']")
    Map.put(context, :conn, conn)
  end
end
