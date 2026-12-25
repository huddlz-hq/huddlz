defmodule BrowserLandingSearchSteps do
  use Cucumber.StepDefinition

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

  step "I am asked what I am into", context do
    Map.update!(context, :conn, &assert_landing_page/1)
  end

  step "I browse everything from the landing page", context do
    Map.update!(context, :conn, &click_link(&1, "Browse everything"))
  end

  step "{string} is in the results", %{args: [title]} = context do
    Map.update!(context, :conn, &assert_has(&1, "h3", text: title))
  end

  step "I open {string} from the results", %{args: [title]} = context do
    Map.update!(context, :conn, &(&1 |> assert_has("h3", text: title) |> click_link(title)))
  end

  step "I am on the page of {string}", %{args: [title]} = context do
    Map.update!(context, :conn, &assert_has(&1, "h1", text: title))
  end

  step "I go back", context do
    evaluate(context.conn, "history.back()", fn _ -> :ok end)
    context
  end

  step "I go forward", context do
    evaluate(context.conn, "history.forward()", fn _ -> :ok end)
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
