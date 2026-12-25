defmodule LandingSearchSteps do
  @moduledoc """
  Steps for the landing page search when the picked place's details are slow
  to arrive. The place details stub waits for the scenario to release it, so
  the search can be submitted, or the place cleared, while it is still
  loading, and the lookup can be made to fail.
  """
  use Cucumber.StepDefinition
  import Huddlz.Test.MoxHelpers
  import Mox
  import PhoenixTest
  import Phoenix.LiveViewTest
  import ExUnit.Assertions

  step "I say I'm into {string}", %{args: [words]} = context do
    on_page(context, &fill_in(&1, "What are you into?", with: words))
  end

  step "I search the landing page for {string}", %{args: [words]} = context do
    on_page(context, &(&1 |> fill_in("What are you into?", with: words) |> submit()))
  end

  step "I pick Austin as my place", context do
    stub_places_autocomplete(%{"aus" => [:austin]})
    stub_place_details(:defaults)

    on_page(context, fn %{view: view} = session ->
      view
      |> element("#location-autocomplete-input")
      |> render_change(%{"location-autocomplete_search" => "aus"})

      render_async(view)
      view |> element("[role='option']", "Austin") |> render_click()
      render_async(view)
      session
    end)
  end

  step "I pick {string} from the location suggestions while its details are still loading",
       %{args: [text]} = context do
    scenario = self()

    stub(Huddlz.MockPlaces, :place_details, fn place_id, _token ->
      send(scenario, {:place_details_requested, self()})

      receive do
        :release -> {:ok, Map.fetch!(known_coords(), place_id)}
        {:fail, reason} -> {:error, reason}
      end
    end)

    session = context[:session] || context[:conn]
    session.view |> element("[role='option']", text) |> render_click()

    assert_receive {:place_details_requested, lookup}
    Map.put(context, :place_details_lookup, lookup)
  end

  step "the search waits for the place", context do
    session = context[:session] || context[:conn]
    assert_path(session, "/")
    assert_has(session, "button", text: "Find huddlz")
    context
  end

  step "the place details arrive", context do
    send(context.place_details_lookup, :release)
    context
  end

  step "the place lookup fails", context do
    session = context[:session] || context[:conn]
    send(context.place_details_lookup, {:fail, {:request_failed, :timeout}})
    render_async(session.view)
    context
  end

  step "the cleared place's lookup finishes", context do
    session = context[:session] || context[:conn]
    send(context.place_details_lookup, :release)
    render_async(session.view)
    context
  end

  step "I reopen Near and erase the place", context do
    session = context[:session] || context[:conn]
    view = session.view

    view |> element("[data-testid='location-display']") |> render_click()

    view
    |> element("#location-autocomplete-input")
    |> render_change(%{"location-autocomplete_search" => ""})

    context
  end

  step "Discover searches without a place", context do
    session = context[:session] || context[:conn]
    %URI{path: path, query: query} = URI.parse(session.current_path)
    assert path == "/discover"
    refute Map.has_key?(URI.decode_query(query || ""), "lat")
    refute_has(session, "[data-testid='location-display']")
    context
  end

  step "Discover opens searching near {string}", %{args: [place]} = context do
    session = context[:session] || context[:conn]
    {path, _flash} = assert_redirect(session.view, 1_000)
    session = visit(session, path)
    assert_has(session, "[data-testid='location-display'][value='#{place}']")
    Map.merge(context, %{session: session, conn: session})
  end

  defp on_page(context, act) do
    session = act.(context[:session] || context[:conn])
    Map.merge(context, %{session: session, conn: session})
  end
end
