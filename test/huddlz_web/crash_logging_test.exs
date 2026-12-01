defmodule HuddlzWeb.CrashLoggingTest do
  use HuddlzWeb.ConnCase, async: false

  import Phoenix.LiveViewTest, only: [live: 1]

  alias Phoenix.LiveView.{Controller, Router}

  defmodule FailingLive do
    use Phoenix.LiveView, log: false

    @impl true
    def mount(_params, %{"failure" => failure, "token" => token}, socket) do
      if connected?(socket) and failure == "mount" do
        # A failure below the database adapter fills the production backtrace.
        Huddlz.Repo.transact(fn -> Enum.map([token], &String.to_integer/1) end)
      end

      {:ok, assign(socket, fail_render?: connected?(socket), token: token)}
    end

    @impl true
    def render(assigns) do
      ~H"""
      <div><.result :if={@fail_render?} token={@token} /></div>
      """
    end

    defp result(assigns) do
      Map.fetch!(assigns, :result)
    end
  end

  defmodule FailingWorker do
    use Oban.Worker, queue: :crash_logging

    @impl true
    def perform(%Oban.Job{args: %{"token" => token}}),
      do: Huddlz.Repo.get!(Huddlz.Accounts.User, token)
  end

  @moduletag :tmp_dir
  setup %{tmp_dir: dir} do
    depth = :erlang.system_flag(:backtrace_depth, 8)
    level = Logger.level()

    on_exit(fn ->
      :erlang.system_flag(:backtrace_depth, depth)
      Logger.configure(level: level)
    end)

    Logger.configure(level: :info)

    path = Path.join(dir, "crashes.log")

    opts = %{
      filters: Application.fetch_env!(:logger, :default_handler)[:filters],
      formatter: Logger.default_formatter(),
      config: %{file: String.to_charlist(path)}
    }

    :ok = :logger.add_handler(:crash_logging_test, :logger_std_h, opts)
    on_exit(fn -> :logger.remove_handler(:crash_logging_test) end)
    {:ok, log_path: path}
  end

  for {phase, exception} <- [{"mount", ArgumentError}, {"render", KeyError}] do
    test "a connected #{phase} failure logs its type and location", %{log_path: path} do
      token = "private-link-marker"
      csrf = "private-csrf-marker"

      conn =
        build_conn(:get, "/email-change/" <> token)
        |> init_test_session(%{"_csrf_token" => csrf})
        |> put_private(:phoenix_endpoint, @endpoint)
        |> Router.fetch_live_flash([])
        |> Controller.live_render(FailingLive,
          session: %{"failure" => unquote(phase), "token" => token}
        )

      [session] =
        Floki.attribute(
          Floki.parse_document!(conn.resp_body),
          "[data-phx-session]",
          "data-phx-session"
        )

      Process.flag(:trap_exit, true)
      catch_exit(live(conn))

      log = read_log(path)
      assert log =~ inspect(unquote(exception))
      assert log =~ ~r/\.exs?:\d+/
      refute log =~ token
      refute log =~ csrf
      refute log =~ session
      refute log =~ "Last message:"
    end
  end

  test "a failed job logs its type and location without job arguments", %{log_path: path} do
    marker = "private-job-marker"
    %{"token" => marker} |> FailingWorker.new() |> Oban.insert!()

    supervisor = start_supervised!(Task.Supervisor)

    task =
      Task.Supervisor.async_nolink(supervisor, Oban, :drain_queue, [
        [queue: :crash_logging, with_safety: false]
      ])

    assert {:exit, {%Ecto.Query.CastError{}, _}} = Task.yield(task)

    log = read_log(path)
    assert log =~ "Ecto.Query.CastError"
    assert log =~ ~r/\.ex:\d+/
    refute log =~ marker
  end

  defp read_log(path) do
    :ok = :logger_std_h.filesync(:crash_logging_test)
    File.read!(path)
  end
end
