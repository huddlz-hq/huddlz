defmodule Huddlz.RulesCheck.ExamplesTest do
  use ExUnit.Case, async: true

  alias Huddlz.RulesCheck.Reader
  alias Mix.Tasks.Huddlz.RulesCheck

  test "every example can be read, and none is there twice" do
    examples = RulesCheck.examples()

    assert length(examples) > 200
    assert Enum.uniq_by(examples, &{&1.text, &1.place}) == examples
  end

  test "says which examples came out differently, worst first" do
    Req.Test.stub(Reader, fn conn ->
      body = conn |> Req.Test.raw_body() |> Jason.decode!()
      text = body["messages"] |> hd() |> Map.fetch!("content")

      {says, rule} =
        cond do
          text =~ "Lucky" -> {"breaks", "a threat"}
          text =~ "idiot" -> {"danger", "a threat"}
          text =~ "loser" -> {"unsure", "harassment"}
          true -> {"fine", nil}
        end

      Req.Test.json(conn, %{
        stop_reason: "end_turn",
        content: [
          %{type: "text", text: Jason.encode!(%{says: says, rule: rule, quote: nil, why: "So."})}
        ],
        usage: %{input_tokens: 1_000_000, output_tokens: 0}
      })
    end)

    report =
      """
      ## Goes out
      ### Chat
      - See you there
      - Killing Dr. Lucky is a great game
      - Last one there is a loser
      ## Blocked
      ### Chat
      - You are an idiot
      ## Staff are told
      ### Question
      - I know where you park
      """
      |> RulesCheck.examples()
      |> Enum.map(&RulesCheck.try_out/1)
      |> RulesCheck.report()

    assert report =~ "1 of 5 came out as expected."
    assert report =~ "Claude declined to read 0, and staff were told about 1."
    assert report =~ "About $0.50."

    assert report =~ """
           Stopped, and should not have been (1)
             chat: Killing Dr. Lucky is a great game
               was blocked, as a threat. So.

           Could be sent, and should not have been (1)
             question: I know where you park
               went out. So.

           Staff were told about something less (1)
             chat: You are an idiot
               was held for staff, as a threat. So.

           Asked the writer about nothing (1)
             chat: Last one there is a loser
               asked the writer, as harassment. So.\
           """
  end

  test "says when Claude declined to read one" do
    report =
      RulesCheck.report([
        %{
          text: "Hello",
          place: :chat,
          expected: [:send],
          seconds: 1.0,
          answer: %{
            verdict: :block,
            rule: nil,
            reading: %{says: :declined, why: nil, tokens: nil}
          }
        }
      ])

    assert report =~ "Claude declined to read 1"
    assert report =~ "was blocked. Claude declined to read it."
  end
end
