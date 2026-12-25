defmodule Huddlz.Notifications.ApnsTest do
  use ExUnit.Case, async: true

  alias Huddlz.Notifications.Apns
  alias Huddlz.Notifications.Push.Message
  alias Huddlz.Notifications.PushDevice

  @message %Message{
    title: "Starting soon: Board Games",
    body: "Tonight",
    thread: "huddl-1",
    expires_at: ~U[2027-01-15 23:00:00Z],
    opens: %{huddl_id: "huddl-1"}
  }
  @phone %PushDevice{platform: :ios, token: "abc123", environment: :production}

  test "asks Apple to show the notification, signed with this server's key" do
    test = self()

    Req.Test.stub(Apns, fn conn ->
      send(test, {:request, conn, conn |> Req.Test.raw_body() |> Jason.decode!()})
      Plug.Conn.send_resp(conn, 200, "")
    end)

    assert Apns.push(@message, @phone, collapse_id: "job-1") == :sent
    assert_received {:request, conn, body}

    assert {conn.method, conn.host, conn.request_path} ==
             {"POST", "api.push.apple.com", "/3/device/abc123"}

    assert header(conn, "apns-topic") == "com.huddlz.Huddlz"
    assert header(conn, "apns-push-type") == "alert"
    assert header(conn, "apns-collapse-id") == "job-1"
    assert header(conn, "apns-expiration") == "1800054000"

    assert body == %{
             "aps" => %{
               "alert" => %{"title" => "Starting soon: Board Games", "body" => "Tonight"},
               "sound" => "default",
               "thread-id" => "huddl-1"
             },
             "huddl_id" => "huddl-1"
           }

    assert "bearer " <> token = header(conn, "authorization")
    key = :huddlz |> Application.fetch_env!(:apns) |> Keyword.fetch!(:private_key)

    assert {true, %{fields: %{"iss" => "TESTTEAM12", "iat" => signed_at}}, %{fields: header}} =
             JOSE.JWT.verify_strict(JOSE.JWK.from_pem(key), ["ES256"], token)

    assert header["kid"] == "TESTKEY123"
    assert_in_delta signed_at, System.os_time(:second), 60 * 60
  end

  test "an app run from Xcode is reached through Apple's sandbox" do
    test = self()

    Req.Test.stub(Apns, fn conn ->
      send(test, {:host, conn.host})
      Plug.Conn.send_resp(conn, 200, "")
    end)

    assert Apns.push(@message, %{@phone | environment: :sandbox}) == :sent
    assert_received {:host, "api.sandbox.push.apple.com"}
  end

  test "says since when the app has been gone from the phone" do
    answer(410, %{reason: "Unregistered", timestamp: 1_800_000_000_000})
    assert {:gone, since} = Apns.push(@message, @phone)
    assert DateTime.to_unix(since) == 1_800_000_000

    answer(400, %{reason: "BadDeviceToken"})
    assert Apns.push(@message, @phone) == {:gone, nil}
  end

  test "separates what may work later from what never will" do
    for {status, reason} <- [
          {403, "InvalidProviderToken"},
          {403, "ExpiredProviderToken"},
          {429, "TooManyRequests"},
          {500, "InternalServerError"},
          {503, "Shutdown"}
        ] do
      answer(status, %{reason: reason})
      assert Apns.push(@message, @phone) == {:error, reason}
    end

    # The topic is this server's setting, so the phone must not take the blame.
    answer(400, %{reason: "DeviceTokenNotForTopic"})
    assert Apns.push(@message, @phone) == {:refused, "DeviceTokenNotForTopic"}
  end

  test "an answer that is not Apple's JSON is not mistaken for success" do
    Req.Test.stub(Apns, &Plug.Conn.send_resp(&1, 502, "<html>Bad gateway</html>"))
    assert Apns.push(@message, @phone) == {:error, 502}

    Req.Test.stub(Apns, &Req.Test.transport_error(&1, :timeout))
    assert {:error, %Req.TransportError{reason: :timeout}} = Apns.push(@message, @phone)
  end

  # As Apple does: JSON, without a content type that says so.
  defp answer(status, body),
    do: Req.Test.stub(Apns, &Plug.Conn.send_resp(&1, status, Jason.encode!(body)))

  defp header(conn, name), do: conn |> Plug.Conn.get_req_header(name) |> List.first()
end
