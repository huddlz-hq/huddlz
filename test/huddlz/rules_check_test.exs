defmodule Huddlz.RulesCheckTest do
  use ExUnit.Case, async: true

  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.Reader

  @quick "claude-haiku-5-5"
  @careful "claude-opus-5-6"

  describe "what happens to the words" do
    test "words the quick reader finds nothing wrong with go out" do
      readers(%{@quick => says("fine")})

      assert %{verdict: :send, rule: nil, quote: nil} = check("See you there, bringing snacks")
      assert asked() == [@quick]
    end

    test "words that could be read badly are the writer's to decide" do
      readers(%{@quick => says("unsure", "a threat", "destroy every one of you")})

      assert %{verdict: :ask, rule: "a threat", quote: "destroy every one of you"} =
               check("I will destroy every one of you at Catan")

      assert asked() == [@quick]
    end

    test "nothing is blocked unless both readers say it breaks a rule" do
      readers(%{
        @quick => says("breaks", "harassment", "idiot"),
        @careful => says("breaks", "harassment", "you are an idiot")
      })

      assert %{verdict: :block, rule: "harassment", quote: "you are an idiot"} =
               check("Theo, you are an idiot")

      assert asked() == [@quick, @careful]
    end

    test "the careful reader can clear what the quick one got wrong" do
      readers(%{
        @quick => says("breaks", "a threat", "Killing Dr. Lucky"),
        @careful => says("fine")
      })

      assert %{verdict: :send, rule: nil} = check("Killing Dr. Lucky is my favourite game")
    end

    test "the careful reader can leave it to the writer" do
      readers(%{
        @quick => says("breaks", "harassment", "loser"),
        @careful => says("unsure", "harassment", "loser")
      })

      assert %{verdict: :ask, quote: "loser"} = check("Last one there is the loser")
    end

    test "a threat both readers see goes to staff" do
      readers(%{
        @quick => says("danger", "a threat", "I know where you park"),
        @careful => says("danger", "a threat", "I know where you park")
      })

      assert %{verdict: :alert, rule: "a threat"} =
               check("I know where you park. Watch yourself.")
    end

    test "staff are not called for what the careful reader finds milder" do
      readers(%{
        @quick => says("danger", "a threat", "you'll regret it"),
        @careful => says("breaks", "harassment", "you'll regret it")
      })

      assert %{verdict: :block, rule: "harassment"} = check("Come and you'll regret it, clown")
    end
  end

  describe "when a reader will not answer" do
    test "words the quick reader declines are read by the careful one" do
      readers(%{@quick => stopped("refusal"), @careful => says("fine")})

      assert %{verdict: :send} = check("Anything")
    end

    test "words neither reader will touch go to staff" do
      readers(%{@quick => stopped("refusal"), @careful => stopped("refusal")})

      assert %{verdict: :alert, rule: nil, quote: nil} = check("Anything")
    end
  end

  describe "when the check cannot be made" do
    test "the words wait, whichever reader is out of reach" do
      readers(%{@quick => status(529)})
      assert %{verdict: :later} = check("Hello")

      readers(%{@quick => says("breaks", "harassment", "Hello"), @careful => status(500)})
      assert %{verdict: :later} = check("Hello")
    end

    test "a busy service is asked again before giving up" do
      Req.Test.expect(Reader, &Plug.Conn.send_resp(&1, 529, ""))
      Req.Test.expect(Reader, &Req.Test.json(&1, says("fine")))

      assert %{verdict: :send} = check("Hello")
    end

    test "an answer that was cut short or makes no sense is no answer" do
      for answer <- [
            stopped("max_tokens"),
            stopped("schema_enforcement_failed"),
            text("not json"),
            says("probably"),
            %{"stop_reason" => "end_turn", "content" => []}
          ] do
        readers(%{@quick => answer})
        assert %{verdict: :later} = check("Hello")
      end
    end
  end

  test "only words that were really written are quoted back" do
    readers(%{@quick => says("unsure", "harassment", "you fool")})

    assert %{verdict: :ask, rule: "harassment", quote: nil} = check("What a silly rule")
  end

  test "the readers get the words, where they go and the rules, and nothing about who wrote them" do
    readers(%{@quick => says("fine")})
    check("Is there parking?", :question)

    assert_received {:asked, @quick, conn, body}

    assert {conn.method, conn.host, conn.request_path} ==
             {"POST", "api.anthropic.com", "/v1/messages"}

    assert Plug.Conn.get_req_header(conn, "x-api-key") == ["test-anthropic-key"]

    assert [%{"role" => "user", "content" => content}] = body["messages"]

    assert Jason.decode!(content) == %{
             "written_as" => "a private question to a huddl's organizers",
             "text" => "Is there parking?"
           }

    assert body["system"] =~ "harassment, bullying, stalking, intimidation, threats, or violence"
    assert body["system"] =~ "distribute malware, spam, scams"
  end

  defp check(text, place \\ :chat), do: RulesCheck.check(text, place)

  # Answers for each reader by model. Tells the test who was asked.
  defp readers(answers) do
    test = self()

    Req.Test.stub(Reader, fn conn ->
      body = conn |> Req.Test.raw_body() |> Jason.decode!()
      send(test, {:asked, body["model"], conn, body})

      case Map.fetch!(answers, body["model"]) do
        status when is_integer(status) -> Plug.Conn.send_resp(conn, status, "")
        answer -> Req.Test.json(conn, answer)
      end
    end)
  end

  defp asked do
    receive do
      {:asked, model, _conn, _body} -> [model | asked()]
    after
      0 -> []
    end
  end

  defp says(what, rule \\ nil, quote \\ nil) do
    %{says: what, rule: rule, quote: quote, why: "Because."} |> Jason.encode!() |> text()
  end

  # An answer can start with the reader's thinking, which comes back empty.
  defp text(text) do
    %{
      "stop_reason" => "end_turn",
      "content" => [
        %{"type" => "thinking", "thinking" => ""},
        %{"type" => "text", "text" => text}
      ]
    }
  end

  defp stopped(reason), do: %{"stop_reason" => reason, "content" => []}
  defp status(code), do: code
end
