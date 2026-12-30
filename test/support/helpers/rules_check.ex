defmodule Huddlz.Test.Helpers.RulesCheck do
  @moduledoc "Stands in for the AI that reads people's words."

  alias Huddlz.Accounts
  alias Huddlz.RulesCheck.Reader

  @doc """
  Has both readers say the same about everything they read. The test gets
  `:words_read` each time. `meanwhile` runs while the words are being read.
  """
  def check_says(says, rule \\ nil, quote \\ nil, meanwhile \\ fn -> :ok end) do
    test = self()
    answer = Jason.encode!(%{says: says, rule: rule, quote: quote, why: "Because."})

    Req.Test.stub(Reader, fn conn ->
      send(test, :words_read)
      meanwhile.()

      Req.Test.json(conn, %{
        "stop_reason" => "end_turn",
        "content" => [%{"type" => "text", "text" => answer}]
      })
    end)
  end

  @doc """
  Has the readers be out of reach, without making the test wait. The test gets
  `:words_read` for each try, and `meanwhile` runs during it.
  """
  def check_unreachable(meanwhile \\ fn -> :ok end) do
    test = self()

    Req.Test.stub(Reader, fn conn ->
      send(test, :words_read)
      meanwhile.()

      conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(503, "")
    end)
  end

  @doc "Something to do during the first reading and no other, whoever's words they are."
  def once(meanwhile) do
    readings = :counters.new(1, [])

    fn ->
      :counters.add(readings, 1, 1)
      if :counters.get(readings, 1) == 1, do: meanwhile.()
    end
  end

  @doc "The same person, having agreed to have their words read."
  def agreed(user), do: Accounts.agree_to_rules_check!(user, actor: user)
end
