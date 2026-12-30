defmodule Huddlz.RulesCheckTest do
  use ExUnit.Case, async: true

  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.Reader
  alias Huddlz.SeeThrough

  @quick "claude-haiku-5-5"
  @careful "claude-opus-5-6"

  describe "how long it takes" do
    test "both readers together get only so long" do
      readers(%{@quick => says("breaks", "harassment", "idiot"), @careful => :slow})

      assert %{verdict: :later, rule: nil, quote: nil} =
               RulesCheck.check("Theo, you are an idiot", :chat, within: 300)

      assert asked() == [@quick, @careful]
    end

    test "a server that's stopping gives it that long" do
      {:ok, fly} = File.read("fly.toml")
      [_, seconds] = Regex.run(~r/^kill_timeout = (\d+)$/m, fly)
      jobs = Application.fetch_env!(:huddlz, Oban)[:shutdown_grace_period]
      http = Application.fetch_env!(:huddlz, HuddlzWeb.Endpoint)[:http]
      requests = http[:thousand_island_options][:shutdown_timeout]

      # Saving what comes of it can wait on the database, for 15 seconds a query.
      saving = :timer.seconds(30)
      assert requests >= RulesCheck.longest() + saving
      assert SeeThrough.longest() >= RulesCheck.longest() + saving

      # One after the other. Pages only have to be told to go.
      pages = :timer.seconds(5)

      assert :timer.seconds(String.to_integer(seconds)) >=
               SeeThrough.longest() + pages + requests + jobs
    end
  end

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

  describe "when Claude declines to read the words" do
    test "a quick reader that declines has them read by the careful one" do
      for {careful, verdict} <- [
            {says("fine"), :send},
            {says("unsure", "harassment"), :ask},
            {says("breaks", "harassment"), :block},
            {says("danger", "a threat"), :alert}
          ] do
        readers(%{@quick => stopped("refusal"), @careful => careful})

        assert %{verdict: ^verdict} = check("Anything")
      end
    end

    test "a careful reader that declines leaves the quick one's answer standing" do
      readers(%{
        @quick => says("breaks", "something illegal", "a fake ID"),
        @careful => stopped("refusal")
      })

      assert %{verdict: :block, rule: "something illegal", quote: "a fake ID"} =
               check("I can get you a fake ID")

      readers(%{@quick => says("danger", "a threat"), @careful => stopped("refusal")})
      assert %{verdict: :alert, rule: "a threat"} = check("Anything")
    end

    test "words nobody will read are stopped, without calling staff" do
      readers(%{@quick => stopped("refusal"), @careful => stopped("refusal")})

      assert %{verdict: :block, rule: nil, quote: nil} = check("Anything")
    end
  end

  describe "when the check cannot be made" do
    test "the words wait, whichever reader is out of reach" do
      readers(%{@quick => status(529)})
      assert %{verdict: :later} = check("Hello")

      readers(%{@quick => says("breaks", "harassment", "Hello"), @careful => status(500)})
      assert %{verdict: :later} = check("Hello")
    end

    test "a busy or unreachable service is asked again before giving up" do
      for fails <- [&busy(&1, 529), &Req.Test.transport_error(&1, :timeout)] do
        Req.Test.expect(Reader, fails)
        Req.Test.expect(Reader, &Req.Test.json(&1, says("fine")))

        assert %{verdict: :send} = check("Hello")
      end
    end

    test "it is not asked again when Anthropic says not to, or to wait too long" do
      for header <- [{"x-should-retry", "false"}, {"retry-after", "60"}, {"retry-after", "0.5"}],
          body <- ["", "not json"] do
        Req.Test.expect(Reader, fn conn ->
          conn
          |> Plug.Conn.merge_resp_headers([header, {"content-type", "application/json"}])
          |> Plug.Conn.send_resp(429, body)
        end)

        assert %{verdict: :later} = check("Hello")
        Req.Test.verify!(Reader)
      end
    end

    test "an answer that was cut short or makes no sense is no answer" do
      for answer <- [
            stopped("max_tokens"),
            stopped("schema_enforcement_failed"),
            text("not json"),
            text(~s({"says": "fine"})),
            text(nil),
            says("probably"),
            %{"stop_reason" => "end_turn", "content" => []},
            %{"stop_reason" => "end_turn", "content" => "bad"},
            %{"stop_reason" => "end_turn", "content" => ["bad"]},
            %{"stop_reason" => %{}},
            %{"error" => %{"type" => %{}}}
          ] do
        readers(%{@quick => answer})
        assert %{verdict: :later} = check("Hello")
      end
    end
  end

  test "what a reader says decides, however it fills in the rest" do
    for {answer, verdict, rule} <- [
          {says("fine", "harassment", "Hello"), :send, nil},
          {says("Unsure", "Spam or a Scam"), :ask, "spam or a scam"},
          {says("unsure"), :ask, nil},
          {says("unsure", "being rude"), :ask, nil}
        ] do
      readers(%{@quick => answer})
      assert %{verdict: ^verdict, rule: ^rule, quote: nil} = check("Hello")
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

  test "nothing but words written at a known place leaves the server" do
    readers(%{@quick => says("fine")})

    for {text, place} <- [
          {%{"text" => "Hello", "member_id" => "123"}, :chat},
          {nil, :chat},
          {"Hello", :somewhere},
          {<<255>>, :chat}
        ] do
      assert catch_error(check(text, place))
      assert catch_error(Reader.read(:quick, text, place))
    end

    assert asked() == []
  end

  test "an answer from a model Claude handed over to is put down to that model" do
    readers(%{
      @quick => says("breaks", "something illegal"),
      @careful =>
        "fine"
        |> says()
        |> Map.merge(%{
          "model" => "claude-opus-4-8",
          "usage" => %{
            "input_tokens" => 412,
            "output_tokens" => 26,
            "iterations" => [
              %{
                "type" => "message",
                "model" => @careful,
                "input_tokens" => 535,
                "output_tokens" => 0
              },
              %{
                "type" => "fallback_message",
                "model" => "claude-opus-4-8",
                "input_tokens" => 412,
                "output_tokens" => 26
              }
            ]
          }
        })
    })

    assert %{verdict: :send, readings: [_quick, careful]} = check("Introduction to lock picking")

    assert %{
             model: "claude-opus-4-8",
             tokens: [{@careful, 535, 0}, {"claude-opus-4-8", 412, 26}]
           } = careful
  end

  test "a model that isn't named is put down to the one that was asked" do
    readers(%{@quick => Map.put(says("fine"), "model", %{})})
    assert %{readings: [%{model: @quick}]} = check("Hello")
  end

  test "token counts that make no sense are left out" do
    for usage <- [
          "lots",
          %{"input_tokens" => 5},
          %{"input_tokens" => -5, "output_tokens" => 5},
          %{"iterations" => [%{"input_tokens" => 5}]}
        ] do
      readers(%{@quick => Map.put(says("fine"), "usage", usage)})
      assert %{verdict: :send, readings: [%{tokens: []}]} = check("Hello")
    end
  end

  defp check(text, place \\ :chat), do: RulesCheck.check(text, place)

  # Answers for each reader by model. Tells the test who was asked.
  defp readers(answers) do
    test = self()

    Req.Test.stub(Reader, fn conn ->
      body = conn |> Req.Test.raw_body() |> Jason.decode!()
      send(test, {:asked, body["model"], conn, body})

      case Map.fetch!(answers, body["model"]) do
        :slow -> Process.sleep(:infinity)
        status when is_integer(status) -> busy(conn, status)
        answer -> Req.Test.json(conn, answer)
      end
    end)
  end

  # Asks to be tried again at once, so the tests don't wait.
  defp busy(conn, status),
    do: conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(status, "")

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
