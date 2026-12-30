defmodule Huddlz.RulesCheckTest do
  use ExUnit.Case, async: true

  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.Reader
  alias Huddlz.SeeThrough

  describe "how long it takes" do
    test "a check gets only so long" do
      reader(:slow)

      assert RulesCheck.check("Theo, you are an idiot", :chat, within: 100) ==
               %{verdict: :later, rule: nil, quote: nil, reading: nil}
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
    test "words with nothing wrong go out" do
      reader(says("fine"))

      assert %{verdict: :send, rule: nil, quote: nil} = check("See you there, bringing snacks")
    end

    test "words that could be read badly are the writer's to decide" do
      reader(says("unsure", "a threat", "destroy every one of you"))

      assert %{verdict: :ask, rule: "a threat", quote: "destroy every one of you"} =
               check("I will destroy every one of you at Catan")
    end

    test "words that break a rule are stopped" do
      reader(says("breaks", "harassment", "you are an idiot"))

      assert %{verdict: :block, rule: "harassment", quote: "you are an idiot"} =
               check("Theo, you are an idiot")
    end

    test "a threat goes to staff" do
      reader(says("danger", "a threat", "I know where you park"))

      assert %{verdict: :alert, rule: "a threat"} =
               check("I know where you park. Watch yourself.")
    end

    test "words Claude declines to read are stopped, without calling staff" do
      reader(stopped("refusal"))

      assert %{verdict: :block, rule: nil, quote: nil} = check("Anything")
    end

    test "everything is read once, by the one model" do
      answers = [stopped("refusal") | Enum.map(["fine", "unsure", "breaks", "danger"], &says/1)]

      for answer <- answers do
        reader(answer)
        check("Theo, you are an idiot")

        assert_received {:asked, conn, body}
        refute_received {:asked, _conn, _body}
        assert %{"model" => "claude-haiku-5-5", "output_config" => %{"effort" => "medium"}} = body
        refute Map.has_key?(body, "fallbacks")
        assert Plug.Conn.get_req_header(conn, "anthropic-beta") == []
      end
    end
  end

  describe "when the check cannot be made" do
    test "the words wait while the reader is out of reach" do
      for status <- [529, 500] do
        reader(status)
        assert %{verdict: :later} = check("Hello")
      end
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
        reader(answer)
        assert %{verdict: :later} = check("Hello")
      end
    end
  end

  test "what the reader says decides, however it fills in the rest" do
    for {answer, verdict, rule} <- [
          {says("fine", "harassment", "Hello"), :send, nil},
          {says("Unsure", "Spam or a Scam"), :ask, "spam or a scam"},
          {says("unsure"), :ask, nil},
          {says("unsure", "being rude"), :ask, nil}
        ] do
      reader(answer)
      assert %{verdict: ^verdict, rule: ^rule, quote: nil} = check("Hello")
    end
  end

  test "only words that were really written are quoted back" do
    reader(says("unsure", "harassment", "you fool"))

    assert %{verdict: :ask, rule: "harassment", quote: nil} = check("What a silly rule")
  end

  test "the reader gets the words, where they go and the rules, and nothing about who wrote them" do
    reader(says("fine"))
    check("Is there parking?", :question)

    assert_received {:asked, conn, body}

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
    reader(says("fine"))

    for {text, place} <- [
          {%{"text" => "Hello", "member_id" => "123"}, :chat},
          {nil, :chat},
          {"Hello", :somewhere},
          {<<255>>, :chat}
        ] do
      assert catch_error(check(text, place))
      assert catch_error(Reader.read(text, place))
    end

    refute_received {:asked, _conn, _body}
  end

  test "token counts that make no sense are left out" do
    for usage <- [
          "lots",
          %{"input_tokens" => 5},
          %{"input_tokens" => -5, "output_tokens" => 5}
        ] do
      reader(Map.put(says("fine"), "usage", usage))
      assert %{verdict: :send, reading: %{tokens: nil}} = check("Hello")
    end
  end

  defp check(text, place \\ :chat), do: RulesCheck.check(text, place)

  # What Claude answers. Tells the test what it was asked.
  defp reader(answer) do
    test = self()

    Req.Test.stub(Reader, fn conn ->
      body = conn |> Req.Test.raw_body() |> Jason.decode!()
      send(test, {:asked, conn, body})

      case answer do
        :slow -> Process.sleep(:infinity)
        status when is_integer(status) -> busy(conn, status)
        answer -> Req.Test.json(conn, answer)
      end
    end)
  end

  # Asks to be tried again at once, so the tests don't wait.
  defp busy(conn, status),
    do: conn |> Plug.Conn.put_resp_header("retry-after", "0") |> Plug.Conn.send_resp(status, "")

  defp says(what, rule \\ nil, quote \\ nil) do
    %{says: what, rule: rule, quote: quote, why: "Because."} |> Jason.encode!() |> text()
  end

  # An answer can start with Claude's thinking, which comes back empty.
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
end
