defmodule BrowserLandingSearchSteps do
  use Cucumber.StepDefinition

  import Huddlz.Test.BrowserHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3, press: 3]

  @search "#landing-search input"

  step "I have opened the landing page in a browser", context do
    conn = context.conn |> visit("/") |> assert_landing_page()
    Map.put(context, :conn, conn)
  end

  step "I search the landing page for {string}", %{args: [words]} = context do
    search(context, words)
  end

  step "I can search the landing page for {string}", %{args: [words]} = context do
    context |> Map.update!(:conn, &assert_landing_page/1) |> search(words)
  end

  # Where the crowd is drawn the cards wait for it, so being on the page is not enough.
  step "{string} is there to open", %{args: [title]} = context do
    conn =
      context.conn
      |> assert_has("h3.card-title", text: title)
      |> assert_browser("getComputedStyle(document.querySelector('.card')).opacity === '1'")

    Map.put(context, :conn, conn)
  end

  step "I go back", context do
    evaluate(context.conn, "history.back()", fn _ -> :ok end)
    context
  end

  step "nobody has started {string}", %{args: [words]} = context do
    conn =
      context.conn
      |> assert_has("h1", text: "Results for “#{words}”")
      |> assert_has("h3", text: "Nothing matches those filters")

    Map.put(context, :conn, conn)
  end

  defp assert_landing_page(conn) do
    conn |> assert_has(".phx-connected") |> assert_has("h1", text: "What are you into?")
  end

  defp search(context, words) do
    conn =
      context.conn
      |> fill_in("What are you into?", with: words)
      |> press(@search, "Enter")

    Map.put(context, :conn, conn)
  end
end
