defmodule MaintenanceModeSteps do
  use Cucumber.StepDefinition
  import ExUnit.Assertions
  import ExUnit.Callbacks
  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2]
  @endpoint HuddlzWeb.Endpoint

  step "huddlz is down for maintenance", _context do
    put_maintenance_mode(true)
    :ok
  end

  step "huddlz is back from maintenance", _context do
    put_maintenance_mode(false)
    :ok
  end

  step "a visitor opens the discover page address", context do
    {:ok, Map.put(context, :page, get(build_conn(), "/discover"))}
  end

  step "they are told huddlz will be right back", context do
    assert html_response(context.page, 503) =~ "We’ll be right back."
    :ok
  end

  step "search engines are told the page is only temporarily unavailable", context do
    assert context.page.status == 503
    assert [_seconds] = get_resp_header(context.page, "retry-after")
    :ok
  end

  step "the server still counts as healthy, so visitors keep reaching the page", _context do
    assert response(get(build_conn(), "/healthz"), 200)
    :ok
  end

  step "they see huddlz as usual", context do
    refute html_response(context.page, 200) =~ "We’ll be right back."
    :ok
  end

  defp put_maintenance_mode(on?) do
    before = Application.get_env(:huddlz, :maintenance_mode)
    on_exit(fn -> Application.put_env(:huddlz, :maintenance_mode, before) end)
    Application.put_env(:huddlz, :maintenance_mode, on?)
  end
end
