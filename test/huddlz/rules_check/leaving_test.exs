defmodule Huddlz.RulesCheck.LeavingTest do
  # Changes where the readers are, for the whole app.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Huddlz.RulesCheck.Reader

  # Listens where Claude would be, and tells the test what reaches it.
  setup do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)
    test = self()

    start_supervised!({Task, fn -> listen(listener, test) end})

    options = Application.fetch_env!(:huddlz, :rules_check_req_options)
    on_exit(fn -> Application.put_env(:huddlz, :rules_check_req_options, options) end)

    Application.put_env(:huddlz, :rules_check_req_options,
      url: "http://127.0.0.1:#{port}",
      receive_timeout: 100
    )
  end

  test "the words don't leave when the agreement goes while a connection is being made" do
    still_allowed? = fn ->
      assert_receive :connected
      false
    end

    capture_log(fn ->
      assert %{says: :nothing} = Reader.read(:quick, "See you there", :chat, still_allowed?)
    end)

    assert_receive {:arrived, arrived}
    refute arrived =~ "See you there"
  end

  test "they leave whole while it stands" do
    capture_log(fn -> Reader.read(:quick, "See you there", :chat, fn -> true end) end)

    assert_receive {:arrived, arrived}
    [head, body] = String.split(arrived, "\r\n\r\n")
    assert head =~ "content-length: #{byte_size(body)}\r\n"
    assert head =~ "content-type: application/json"
    assert %{"messages" => [%{"content" => content}]} = Jason.decode!(body)
    assert content =~ "See you there"
  end

  test "they leave again on another try" do
    capture_log(fn -> Reader.read(:quick, "See you there", :chat, fn -> true end) end)

    # Nobody answers the first time, so it's tried once more.
    for _try <- 1..2 do
      assert_receive {:arrived, arrived}, 2_000
      assert arrived =~ "See you there"
    end
  end

  defp listen(listener, test) do
    {:ok, socket} = :gen_tcp.accept(listener)
    send(test, :connected)
    send(test, {:arrived, arrived(socket, "")})
    listen(listener, test)
  end

  defp arrived(socket, so_far) do
    case :gen_tcp.recv(socket, 0, 2_000) do
      {:ok, more} -> arrived(socket, so_far <> more)
      {:error, _closed} -> so_far
    end
  end
end
