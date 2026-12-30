defmodule Huddlz.RulesCheck.NoKeyTest do
  # Takes the key away from the whole server, so nothing else can run beside it.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Huddlz.RulesCheck

  setup do
    kept = Application.fetch_env!(:huddlz, :anthropic)
    on_exit(fn -> Application.put_env(:huddlz, :anthropic, kept) end)
  end

  test "without a key the words wait and are sent to nobody" do
    test = self()

    Req.Test.stub(RulesCheck.Reader, fn conn ->
      send(test, :asked)
      Req.Test.json(conn, %{})
    end)

    for key <- [nil, "", " "] do
      Application.put_env(:huddlz, :anthropic, api_key: key)

      refute RulesCheck.configured?()

      assert capture_log(fn ->
               assert %{verdict: :later} = RulesCheck.check("See you there", :chat)
             end) =~ "no API key"
    end

    refute_received :asked
  end
end
