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
    assert report =~ "2 needed the careful reader, 0 had a reader decline"
    assert report =~ "staff were told about 1."
    assert report =~ "About $8.50."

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

  test "says why the reader that decided did, and who declined" do
    reading = %{says: :danger, model: "quick", why: "A threat.", tokens: []}
    declined = %{says: :declined, model: "careful", why: nil, tokens: []}

    report =
      RulesCheck.report([
        %{
          text: "Hello",
          place: :chat,
          expected: [:send],
          seconds: 1.0,
          answer: %{verdict: :alert, rule: "a threat", readings: [reading, declined]}
        }
      ])

    assert report =~ "was held for staff, as a threat. A threat. careful declined."
  end
end
