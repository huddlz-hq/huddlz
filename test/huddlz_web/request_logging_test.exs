defmodule HuddlzWeb.RequestLoggingTest do
  use HuddlzWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest, only: [live: 2]

  setup do
    level = Logger.level()
    on_exit(fn -> Logger.configure(level: level) end)
    :ok
  end

  test "link requests keep the route visible without retaining credentials", %{conn: conn} do
    Logger.configure(level: :info)
    marker = "private-link-marker"

    for prefix <- ~w(/reset /confirm_new_user /email-change /invitations/email /unsubscribe) do
      log =
        capture_log(fn ->
          if prefix == "/unsubscribe",
            do: get(conn, prefix <> "/" <> marker),
            else: live(conn, prefix <> "/" <> marker)
        end)

      refute log =~ marker
      assert log =~ "GET #{prefix}/:token"
    end

    log = capture_log(fn -> post(conn, "/unsubscribe/" <> marker) end)
    refute log =~ marker
    assert log =~ "POST /unsubscribe/:token"

    log = capture_log(fn -> get(conn, "/healthz") end)
    assert log =~ "GET /healthz"
  end

  @tag :tmp_dir
  test "the production log sink keeps crash locations without request or job arguments", %{
    tmp_dir: dir
  } do
    path = Path.join(dir, "crashes.log")
    filters = Application.get_env(:logger, :default_handler, [])[:filters] || []

    opts = %{
      filters: filters,
      formatter: Logger.default_formatter(),
      config: %{file: String.to_charlist(path)}
    }

    :ok = :logger.add_handler(:request_logging_test, :logger_std_h, opts)
    on_exit(fn -> :logger.remove_handler(:request_logging_test) end)

    for module <- [Phoenix.LiveView.Channel, Oban.Queues.Executor, Bandit.Pipeline] do
      marker = "private-crash-marker"
      stack = [{module, :call, [marker], []}]

      :logger.error("crashed with #{marker}", %{
        crash_reason: {RuntimeError.exception(marker), stack}
      })
    end

    :ok = :logger_std_h.filesync(:request_logging_test)
    log = File.read!(path)
    refute log =~ "private-crash-marker"
    assert log =~ "RuntimeError"
    assert log =~ "Oban.Queues.Executor.call/1"
  end

  test "provider and return-link parameters stay private in diagnostic logs", %{conn: conn} do
    Logger.configure(level: :debug)
    marker = "private-query-marker"

    log =
      capture_log(fn ->
        get(conn, "/social/slack/callback?code=#{marker}&state=#{marker}")
        live(conn, "/sign-in?return_to=%2Finvitations%2Femail%2F#{marker}")
      end)

    assert log =~ "GET /social/slack/callback"
    refute log =~ marker
  end
end
