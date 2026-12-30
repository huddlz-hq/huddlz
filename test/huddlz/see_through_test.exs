defmodule Huddlz.SeeThroughTest do
  use ExUnit.Case, async: true

  alias Huddlz.SeeThrough

  setup do
    %{server: start_supervised!({Task.Supervisor, []}, restart: :temporary)}
  end

  test "whoever asks gets the answer", %{server: server} do
    assert SeeThrough.run(fn -> {:ok, :sent} end, server) == {:ok, :sent}
  end

  test "the work is done when whoever asked is gone, and the server is stopping", ctx do
    test = self()

    work = fn ->
      send(test, {:started, self()})
      receive do: (:go_on -> send(test, :done))
    end

    asker = spawn(fn -> SeeThrough.run(work, ctx.server) end)
    assert_receive {:started, worker}

    Process.exit(asker, :kill)
    stopping = Task.async(fn -> Supervisor.stop(ctx.server, :shutdown) end)
    refute Task.yield(stopping, 50)

    send(worker, :go_on)
    assert_receive :done
    Task.await(stopping)
  end
end
