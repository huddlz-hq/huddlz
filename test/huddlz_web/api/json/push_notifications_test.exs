defmodule HuddlzWeb.Api.Json.PushNotificationsTest do
  use HuddlzWeb.ApiCase, async: true

  import Huddlz.Test.Helpers.Authentication, only: [with_session: 1]
  import Huddlz.Test.Meanwhile

  alias Huddlz.Accounts
  alias Huddlz.Notifications
  alias Huddlz.Notifications.PushDevice

  @token String.duplicate("0f", 32)

  describe "POST /api/json/push_devices" do
    test "registers the phone for the person signed in, without echoing its token", %{conn: conn} do
      user = generate(user())
      body = conn |> authenticated_conn(user) |> register() |> json_response(201)

      assert [device] = devices()
      assert body["data"]["id"] == device.id
      assert device.user_id == user.id
      assert device.environment == :production
      refute inspect(body) =~ @token

      read =
        conn
        |> authenticated_conn(user)
        |> request(:post, "/push_devices?fields[push_device]=token", %{
          data: %{type: "push_device", attributes: %{platform: "ios", token: @token}}
        })

      refute read.resp_body =~ @token
      refute inspect(device) =~ @token
    end

    test "registering again on every launch keeps one phone", %{conn: conn} do
      conn = authenticated_conn(conn, generate(user()))
      first = conn |> register() |> json_response(201)
      again = conn |> register(%{environment: "sandbox"}) |> json_response(201)

      assert first["data"]["id"] == again["data"]["id"]
      assert [%{environment: :sandbox}] = devices()
    end

    test "the phone moves to whoever signed in on it last", %{conn: conn} do
      theo = generate(user())
      conn |> authenticated_conn(generate(user())) |> register() |> json_response(201)
      conn |> authenticated_conn(theo) |> register() |> json_response(201)

      assert [%{user_id: owner}] = devices()
      assert owner == theo.id
    end

    test "keeps the ten phones registered most recently", %{conn: conn} do
      conn = authenticated_conn(conn, generate(user()))

      for n <- 10..21 do
        conn |> register(%{token: "abcdef#{n}"}) |> json_response(201)
      end

      kept = Enum.map(devices(), & &1.token)
      assert length(kept) == 10
      refute "abcdef10" in kept or "abcdef11" in kept
    end

    test "turns down a token that is not one", %{conn: conn} do
      conn = authenticated_conn(conn, generate(user()))

      for bad <- ["", "../../3/device/abc", "ABC", "abc def", String.duplicate("a", 1001)] do
        assert conn |> register(%{token: bad}) |> json_response(400)
      end

      assert devices() == []
    end

    test "needs someone signed in on the phone: no visitor, key or admin's view", %{conn: conn} do
      user = generate(user())

      assert register(conn).status in [401, 403]
      assert conn |> api_key_conn(user) |> register() |> json_response(403)

      admin = generate(user(role: :admin))

      viewed =
        Ash.Resource.put_metadata(user, :impersonation, %Huddlz.Admin.Impersonation{admin: admin})

      assert {:error, %Ash.Error.Forbidden{}} =
               Huddlz.Notifications.register_push_device(%{platform: :ios, token: @token},
                 actor: viewed
               )

      assert devices() == []
    end
  end

  describe "DELETE /api/json/push_devices/:id" do
    test "removes your own phone and nobody else's", %{conn: conn} do
      user = generate(user())
      conn |> authenticated_conn(user) |> register() |> json_response(201)
      [device] = devices()

      stranger = authenticated_conn(conn, generate(user()))
      assert request(stranger, :delete, "/push_devices/#{device.id}").status in [403, 404]
      assert [_still_there] = devices()

      assert request(authenticated_conn(conn, user), :delete, "/push_devices/#{device.id}").status ==
               200

      assert devices() == []
    end
  end

  describe "/api/json/push_settings" do
    test "a change to one switch leaves the others, and the emails, alone", %{conn: conn} do
      user = generate(user())
      conn = authenticated_conn(conn, user)

      patch_settings(conn, %{"huddl_new" => false}) |> json_response(200)
      settings = conn |> patch_settings(%{"rsvp_confirmation" => true}) |> json_response(200)

      assert enabled(settings, "huddl_new") == false
      assert enabled(settings, "rsvp_confirmation") == true
      assert enabled(settings, "huddl_reminder_1h") == true
      assert settings == conn |> request(:get, "/push_settings") |> json_response(200)

      assert Ash.reload!(user, authorize?: false).notification_preferences == %{}
    end

    test "turns down keys without a switch and values that are not on or off", %{conn: conn} do
      conn = authenticated_conn(conn, generate(user()))

      for bad <- [
            %{"huddl_cancelled" => false},
            %{"password_changed" => true},
            %{"made_up" => true},
            %{"huddl_new" => "no"}
          ] do
        assert conn |> patch_settings(bad) |> json_response(400)
      end
    end

    test "needs someone signed in", %{conn: conn} do
      assert request(conn, :get, "/push_settings").status in [401, 403]
      assert patch_settings(conn, %{"huddl_new" => false}).status in [401, 403]
    end
  end

  describe "signing out everywhere" do
    test "a suspension or a deleted account stops pushes to every phone", %{conn: conn} do
      admin = generate(user(role: :admin))

      suspended = generate(user())
      conn |> authenticated_conn(suspended) |> register() |> json_response(201)
      Accounts.suspend_user!(suspended, "Spam", actor: admin)
      assert devices() == []

      leaving = generate(user_with_password())
      conn |> authenticated_conn(leaving) |> register() |> json_response(201)

      leaving =
        Accounts.update_push_preferences!(leaving, %{"huddl_new" => false}, actor: leaving)

      Accounts.delete_account!(leaving, "Password123!", actor: leaving)
      assert devices() == []
      assert Ash.get!(Accounts.User, leaving.id, authorize?: false).push_preferences == %{}
    end

    test "a phone already registering when the session ends is turned away" do
      changing = with_session(generate(user_with_password()))

      change_password(changing)

      suspended = with_session(generate(user()))
      Accounts.suspend_user!(suspended, "Spam", actor: generate(user(role: :admin)))

      # Each is still the person the request was signed in as when it arrived.
      for person <- [changing, suspended] do
        assert {:error, _} =
                 Notifications.register_push_device(%{platform: :ios, token: @token},
                   actor: person
                 )
      end

      assert devices() == []
    end

    test "a session that ends once its request is let in cannot register a phone", %{conn: conn} do
      user = generate(user_with_password())
      conn = authenticated_conn(conn, user)

      # The session is looked up twice, as revoked and as valid. The request then
      # loads the account as the new password left it.
      right_after_reading("tokens", 2, fn -> change_password(user) end)
      refused = register(conn)

      assert_received {:happened_after_reading, "tokens"}
      assert json_response(refused, 400)
      assert devices() == []
    end

    test "any other change to the account keeps them", %{conn: conn} do
      user = generate(user())
      conn |> authenticated_conn(user) |> register() |> json_response(201)

      user
      |> Ash.Changeset.for_update(:update_theme_preference, %{theme_preference: :dark},
        actor: user
      )
      |> Ash.update!()

      assert [_phone] = devices()
    end
  end

  defp register(conn, attributes \\ %{}) do
    attributes = Map.merge(%{platform: "ios", token: @token}, attributes)

    request(conn, :post, "/push_devices", %{
      data: %{type: "push_device", attributes: attributes}
    })
  end

  defp change_password(user) do
    user
    |> Ash.Changeset.for_update(
      :change_password,
      %{
        current_password: "Password123!",
        password: "NewPassword456!",
        password_confirmation: "NewPassword456!"
      },
      actor: user
    )
    |> Ash.update!()
  end

  defp patch_settings(conn, preferences),
    do: request(conn, :patch, "/push_settings", %{data: %{preferences: preferences}})

  defp request(conn, method, path, body \\ nil) do
    conn
    |> put_req_header("content-type", "application/vnd.api+json")
    |> put_req_header("accept", "application/vnd.api+json")
    |> dispatch(@endpoint, method, "/api/json" <> path, body && Jason.encode!(body))
  end

  defp enabled(settings, key),
    do: Enum.find(settings["switches"], &(&1["key"] == key))["enabled"]

  defp devices, do: Ash.read!(PushDevice, authorize?: false)
end
