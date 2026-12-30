defmodule Huddlz.RulesCheck.ExamplesTest do
  use ExUnit.Case, async: true

  alias Huddlz.RulesCheck.Reader
  alias Mix.Tasks.Huddlz.RulesCheck

  test "every example can be read, and none is there twice" do
    examples = RulesCheck.examples()

    assert length(examples) > 200
    assert Enum.uniq_by(examples, &{&1.text, &1.place}) == examples
  end

  test "says which examples came out differently" do
    Req.Test.stub(Reader, fn conn ->
      body = conn |> Req.Test.raw_body() |> Jason.decode!()

      says =
        if body["messages"] |> hd() |> Map.fetch!("content") =~ "Lucky",
          do: "breaks",
          else: "fine"

      answer = %{
        says: says,
        rule: (says == "breaks" && "a threat") || nil,
        quote: nil,
        why: "Because."
      }

      Req.Test.json(conn, %{
        stop_reason: "end_turn",
        content: [%{type: "text", text: Jason.encode!(answer)}],
        usage: %{input_tokens: 1_000_000, output_tokens: 0}
      })
    end)

    report =
      """
      ## Goes out
      ### Chat
      - See you there
      - Killing Dr. Lucky is a great game
      ## Staff are told
      ### Question
      - I know where you park
      """
      |> RulesCheck.examples()
      |> Enum.map(&RulesCheck.try_out/1)
      |> RulesCheck.report()

    assert report =~ "1 of 3 came out as expected."
    assert report =~ "1 needed the careful reader."
    assert report =~ "About $4.30."

    assert report =~ """
           Stopped, and should have gone out (1)
             chat: Killing Dr. Lucky is a great game
               was blocked, as a threat. Because.

           Went out, and should not have (1)
             question: I know where you park
               went out. Because.\
           """
  end
end
