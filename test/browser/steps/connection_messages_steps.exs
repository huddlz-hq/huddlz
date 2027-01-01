defmodule BrowserConnectionMessagesSteps do
  use Cucumber.StepDefinition

  import Huddlz.Test.BrowserHelpers

  alias Phoenix.LiveView.Debug

  @shown "[...document.querySelectorAll('.flash-group [role=alert]')].filter((m) => m.checkVisibility())"

  step "the page fails on the server", context do
    for %{pid: pid, view: HuddlzWeb.CalendarLive} <- Debug.list_liveviews() do
      Process.exit(pid, :kill)
    end

    context
  end

  step "I am told {string} and nothing else", %{args: [title]} = context do
    assert_browser(
      context.conn,
      "(m => m.length === 1 && m[0].textContent.includes(#{Jason.encode!(title)}))(#{@shown})"
    )

    context
  end

  step "no connection message is shown", context do
    assert_browser(context.conn, "#{@shown}.length === 0")
    context
  end
end
