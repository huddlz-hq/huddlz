defmodule HuddlzWeb.Api.AuthControllerTest do
  use HuddlzWeb.ApiCase, async: true
  import Swoosh.TestAssertions

  require Ash.Query

  describe "POST /api/auth/register" do
    test "rejects a contact link without creating an account or sending confirmation", %{
      conn: conn
    } do
      params = %{
        "email" => "name-link-api@example.com",
        "display_name" => "example.com",
        "password" => "correct horse battery staple",
        "password_confirmation" => "correct horse battery staple",
        "legal_acceptance" => true
      }

      response = conn |> post("/api/auth/register", params) |> json_response(422)

      assert Enum.any?(response["errors"], fn error ->
               error["field"] == "display_name" and
                 String.contains?(
                   error["message"],
                   "Choose a display name without links or email addresses."
                 )
             end)

      refute_email_sent()

      corrected = Map.put(params, "display_name", "Alex")
      response = conn |> post("/api/auth/register", corrected) |> json_response(201)
      assert response["user"]["email"] == params["email"]
      assert response["user"]["display_name"] == "Alex"
    end

    test "creates a user and returns a JWT that authenticates the user", %{conn: conn} do
      params = %{
        "email" => "alice+auth-controller@example.com",
        "display_name" => "Alice",
        "password" => "correct horse battery staple",
        "password_confirmation" => "correct horse battery staple",
        "legal_acceptance" => true
      }

      conn = post(conn, "/api/auth/register", params)

      assert %{"token" => token, "user" => user} = json_response(conn, 201)
      assert user["email"] == "alice+auth-controller@example.com"
      assert user["display_name"] == "Alice"
      assert is_binary(user["id"])
      assert is_binary(token)

      assert {:ok, _claims, _user_resource} = AshAuthentication.Jwt.verify(token, :huddlz)
    end

    test "rejects duplicate email with 422", %{conn: conn} do
      _existing = generate(user(email: "taken+auth-controller@example.com"))

      params = %{
        "email" => "taken+auth-controller@example.com",
        "display_name" => "New",
        "password" => "correct horse battery staple",
        "password_confirmation" => "correct horse battery staple",
        "legal_acceptance" => true
      }

      conn = post(conn, "/api/auth/register", params)
      assert %{"errors" => errors} = json_response(conn, 422)
      assert is_list(errors) and errors != []
    end

    test "rejects password shorter than 8 chars with 422", %{conn: conn} do
      params = %{
        "email" => "weak@example.com",
        "display_name" => "Weak",
        "password" => "short",
        "password_confirmation" => "short",
        "legal_acceptance" => true
      }

      conn = post(conn, "/api/auth/register", params)
      assert %{"errors" => errors} = json_response(conn, 422)
      assert is_list(errors) and errors != []
    end

    test "rejects mismatched password confirmation with 422", %{conn: conn} do
      params = %{
        "email" => "mismatch@example.com",
        "display_name" => "Mismatch",
        "password" => "correct horse battery staple",
        "password_confirmation" => "different password",
        "legal_acceptance" => true
      }

      conn = post(conn, "/api/auth/register", params)
      assert %{"errors" => errors} = json_response(conn, 422)
      assert is_list(errors) and errors != []
    end

    test "requires explicit legal acceptance", %{conn: conn} do
      params = %{
        "email" => "no-legal-acceptance@example.com",
        "display_name" => "No Acceptance",
        "password" => "correct horse battery staple",
        "password_confirmation" => "correct horse battery staple"
      }

      conn = post(conn, "/api/auth/register", params)

      assert %{"errors" => errors} = json_response(conn, 422)

      assert Enum.any?(errors, fn error ->
               error["field"] == "legal_acceptance" and
                 String.contains?(error["message"], "Terms of Service")
             end)
    end
  end

  describe "POST /api/auth/sign_in" do
    test "returns a JWT on correct credentials", %{conn: conn} do
      generate(
        user_with_password(
          email: "signin@example.com",
          password: "correct horse battery staple"
        )
      )

      conn =
        post(conn, "/api/auth/sign_in", %{
          "email" => "signin@example.com",
          "password" => "correct horse battery staple"
        })

      assert %{"token" => token, "user" => %{"email" => "signin@example.com"}} =
               json_response(conn, 200)

      assert is_binary(token)
      assert {:ok, _claims, _user_resource} = AshAuthentication.Jwt.verify(token, :huddlz)
    end

    test "returns 401 on wrong password", %{conn: conn} do
      generate(user_with_password(email: "wrong-pass@example.com", password: "Password123!"))

      conn =
        post(conn, "/api/auth/sign_in", %{
          "email" => "wrong-pass@example.com",
          "password" => "totally wrong"
        })

      assert json_response(conn, 401) == %{"error" => "Invalid email or password"}
    end

    test "returns the same 401 shape on unknown email", %{conn: conn} do
      conn =
        post(conn, "/api/auth/sign_in", %{
          "email" => "nobody@example.com",
          "password" => "anything goes here"
        })

      assert json_response(conn, 401) == %{"error" => "Invalid email or password"}
    end
  end

  describe "GET /api/auth/me" do
    test "returns the current user with a valid bearer", %{conn: conn} do
      target = generate(user(email: "me@example.com", display_name: "Me"))

      conn =
        conn
        |> authenticated_conn(target)
        |> get("/api/auth/me")

      assert %{"user" => user} = json_response(conn, 200)
      assert user["id"] == target.id
      assert user["email"] == "me@example.com"
      assert user["display_name"] == "Me"
      assert Map.fetch!(user, "avatar_url") == nil
    end

    test "returns the user's current avatar_url on /me and /sign_in, and null after removal", %{
      conn: conn
    } do
      target =
        generate(
          user_with_password(
            email: "avatar-me@example.com",
            display_name: "Avatar Me",
            password: "correct horse battery staple"
          )
        )

      picture =
        Huddlz.Accounts.ProfilePicture
        |> Ash.Changeset.for_create(
          :create,
          %{
            user_id: target.id,
            filename: "avatar.jpg",
            content_type: "image/jpeg",
            size_bytes: 100,
            storage_path: "/uploads/profile_pictures/#{target.id}/avatar.jpg",
            thumbnail_path: "/uploads/profile_pictures/#{target.id}/avatar_thumb.jpg"
          },
          actor: target
        )
        |> Ash.create!()

      expected = HuddlzWeb.Endpoint.url() <> picture.thumbnail_path

      me_body = conn |> authenticated_conn(target) |> get("/api/auth/me") |> json_response(200)
      assert me_body["user"]["avatar_url"] == expected

      sign_in_body =
        conn
        |> post("/api/auth/sign_in", %{
          "email" => "avatar-me@example.com",
          "password" => "correct horse battery staple"
        })
        |> json_response(200)

      assert sign_in_body["user"]["avatar_url"] == expected

      picture
      |> Ash.Changeset.for_update(:soft_delete, %{}, actor: target)
      |> Ash.update!()

      after_delete =
        conn |> authenticated_conn(target) |> get("/api/auth/me") |> json_response(200)

      assert Map.fetch!(after_delete["user"], "avatar_url") == nil
    end

    test "returns 401 when no bearer is provided", %{conn: conn} do
      conn = get(conn, "/api/auth/me")
      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end

    test "returns 401 when the bearer is malformed", %{conn: conn} do
      conn =
        conn
        |> put_req_header("authorization", "Bearer not.a.real.jwt")
        |> get("/api/auth/me")

      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end

    test "authenticates with an API key in the Authorization header", %{conn: conn} do
      target = generate(user(email: "key-user@example.com"))

      conn =
        conn
        |> api_key_conn(target)
        |> get("/api/auth/me")

      assert %{"user" => %{"id" => id}} = json_response(conn, 200)
      assert id == target.id
    end
  end

  describe "DELETE /api/auth/sign_out" do
    test "revokes the bearer JWT and returns 204", %{conn: conn} do
      user = generate(user())
      authed_conn = authenticated_conn(conn, user)
      bearer = authed_conn |> get_req_header("authorization") |> List.first()

      response = delete(authed_conn, "/api/auth/sign_out")
      assert response.status == 204
      assert response.resp_body == ""

      follow_up =
        build_conn()
        |> put_req_header("authorization", bearer)
        |> get("/api/auth/me")

      assert json_response(follow_up, 401) == %{"error" => "Authentication required"}
    end

    test "returns 401 when no bearer is provided", %{conn: conn} do
      conn = delete(conn, "/api/auth/sign_out")
      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end
  end

  describe "POST /api/auth/api_keys" do
    test "accepts relative days from one through 365 and defaults to 30", %{conn: conn} do
      conn = authenticated_conn(conn, generate(user()))

      for {params, days} <- [
            {%{}, 30},
            {%{"expires_in_days" => 1}, 1},
            {%{"expires_in_days" => "365"}, 365}
          ] do
        earliest = DateTime.add(DateTime.utc_now(), days, :day)

        response =
          conn
          |> post("/api/auth/api_keys", Map.put(params, "name", "Laptop"))
          |> json_response(201)

        latest = DateTime.add(DateTime.utc_now(), days, :day)

        assert {:ok, expiry, 0} = DateTime.from_iso8601(response["expires_at"])
        refute DateTime.before?(expiry, earliest)
        refute DateTime.after?(expiry, latest)
      end
    end

    test "creates an API key for the actor and returns the plaintext once", %{conn: conn} do
      target = generate(user())

      conn =
        conn
        |> authenticated_conn(target)
        |> post("/api/auth/api_keys", %{"name" => "Laptop", "expires_in_days" => 30})

      assert %{"id" => id, "key" => key, "expires_at" => expires_at} = json_response(conn, 201)
      assert is_binary(id)
      assert is_binary(key)
      assert String.starts_with?(key, "huddlz_")
      assert is_binary(expires_at)
    end

    test "the returned key authenticates a follow-up request", %{conn: conn} do
      target = generate(user())

      create_conn =
        conn
        |> authenticated_conn(target)
        |> post("/api/auth/api_keys", %{"name" => "Laptop"})

      assert %{"key" => key} = json_response(create_conn, 201)

      follow_up =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> key)
        |> get("/api/auth/me")

      assert %{"user" => %{"id" => id}} = json_response(follow_up, 200)
      assert id == target.id
    end

    test "requires a name", %{conn: conn} do
      target = generate(user())

      conn =
        conn
        |> authenticated_conn(target)
        |> post("/api/auth/api_keys", %{"expires_in_days" => 30})

      assert %{"errors" => [%{"field" => "name"}]} = json_response(conn, 422)
    end

    test "returns 401 when no bearer is provided", %{conn: conn} do
      conn = post(conn, "/api/auth/api_keys", %{})
      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end

    test "returns a field error for invalid relative days", %{conn: conn} do
      conn = authenticated_conn(conn, generate(user()))

      for {value, message} <- [
            {0, "must be between 1 and 365 days"},
            {366, "must be between 1 and 365 days"},
            {"3.5", "must be an integer"},
            {"banana", "must be an integer"},
            {nil, "must be an integer"}
          ] do
        response =
          post(conn, "/api/auth/api_keys", %{"name" => "Laptop", "expires_in_days" => value})

        assert json_response(response, 422) == %{
                 "errors" => [%{"field" => "expires_in_days", "message" => message}]
               }
      end
    end
  end

  describe "GET /api/auth/api_keys" do
    test "returns only the actor's keys without the plaintext or hash", %{conn: conn} do
      target = generate(user())

      mint_keys =
        for _ <- 1..2 do
          conn
          |> authenticated_conn(target)
          |> post("/api/auth/api_keys", %{"name" => "Laptop"})
          |> json_response(201)
        end

      ids = Enum.map(mint_keys, & &1["id"])

      list_conn =
        conn
        |> authenticated_conn(target)
        |> get("/api/auth/api_keys")

      assert %{"api_keys" => api_keys} = json_response(list_conn, 200)
      returned_ids = Enum.map(api_keys, & &1["id"])
      assert Enum.sort(returned_ids) == Enum.sort(ids)

      for record <- api_keys do
        refute Map.has_key?(record, "key")
        refute Map.has_key?(record, "api_key_hash")
        assert record["name"] == "Laptop"
        assert is_binary(record["created_at"])
        assert is_binary(record["expires_at"])
        assert record["last_used_at"] == nil
        assert record["valid"] == true
      end
    end

    test "does not return another actor's keys", %{conn: conn} do
      me = generate(user())
      other = generate(user())

      conn |> authenticated_conn(other) |> post("/api/auth/api_keys", %{"name" => "Laptop"})

      list_conn =
        conn
        |> authenticated_conn(me)
        |> get("/api/auth/api_keys")

      assert %{"api_keys" => []} = json_response(list_conn, 200)
    end

    test "returns 401 when no bearer is provided", %{conn: conn} do
      conn = get(conn, "/api/auth/api_keys")
      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end
  end

  describe "DELETE /api/auth/api_keys/:id" do
    test "revokes the actor's key and that key no longer authenticates", %{conn: conn} do
      target = generate(user())

      %{"id" => id, "key" => key} =
        conn
        |> authenticated_conn(target)
        |> post("/api/auth/api_keys", %{"name" => "Laptop"})
        |> json_response(201)

      delete_response =
        conn
        |> authenticated_conn(target)
        |> delete("/api/auth/api_keys/#{id}")

      assert delete_response.status == 204

      revoked_attempt =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> key)
        |> get("/api/auth/me")

      assert json_response(revoked_attempt, 401) == %{"error" => "Authentication required"}
    end

    test "returns 404 when trying to delete another actor's key", %{conn: conn} do
      me = generate(user())
      other = generate(user())

      %{"id" => other_id} =
        conn
        |> authenticated_conn(other)
        |> post("/api/auth/api_keys", %{"name" => "Laptop"})
        |> json_response(201)

      delete_response =
        conn
        |> authenticated_conn(me)
        |> delete("/api/auth/api_keys/#{other_id}")

      assert json_response(delete_response, 404) == %{"error" => "Not found"}
    end

    test "returns 401 when no bearer is provided", %{conn: conn} do
      conn = delete(conn, "/api/auth/api_keys/#{Ash.UUID.generate()}")
      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end
  end

  describe "managing API keys with an API key" do
    @sign_in_to_manage %{
      "error" => "Sign in to manage API keys. An API key can't create, list or revoke keys."
    }

    test "a key cannot create another key", %{conn: conn} do
      target = generate(user())

      response =
        conn
        |> api_key_conn(target, name: "Leaked")
        |> post("/api/auth/api_keys", %{"name" => "Successor", "expires_in_days" => 365})

      assert json_response(response, 403) == @sign_in_to_manage
      assert key_names(target) == ["Leaked"]
    end

    test "a key cannot list keys", %{conn: conn} do
      target = generate(user())

      response =
        conn
        |> api_key_conn(target)
        |> get("/api/auth/api_keys")

      assert json_response(response, 403) == @sign_in_to_manage
    end

    test "a key cannot revoke another key or itself", %{conn: conn} do
      target = generate(user())
      api_key_conn(conn, target, name: "Laptop")
      leaked = api_key_conn(conn, target, name: "Leaked")

      for %{id: id} <- keys_of(target) do
        assert leaked |> delete("/api/auth/api_keys/#{id}") |> json_response(403) ==
                 @sign_in_to_manage
      end

      assert key_names(target) == ["Laptop", "Leaked"]
    end

    test "a key is refused the same way whatever it sends", %{conn: conn} do
      with_key = api_key_conn(conn, generate(user()))

      for params <- [%{}, %{"name" => ""}, %{"name" => "Successor", "expires_in_days" => 0}] do
        assert with_key |> post("/api/auth/api_keys", params) |> json_response(403) ==
                 @sign_in_to_manage
      end

      for id <- ["nothing", Ash.UUID.generate()] do
        assert with_key |> delete("/api/auth/api_keys/#{id}") |> json_response(403) ==
                 @sign_in_to_manage
      end
    end

    test "a sign-in still manages keys while a key exists", %{conn: conn} do
      target = generate(user())
      api_key_conn(conn, target, name: "Laptop")
      signed_in = authenticated_conn(conn, target)

      assert %{"id" => id} =
               signed_in
               |> post("/api/auth/api_keys", %{"name" => "Desktop"})
               |> json_response(201)

      assert %{"api_keys" => [_, _]} =
               signed_in |> get("/api/auth/api_keys") |> json_response(200)

      assert signed_in |> delete("/api/auth/api_keys/#{id}") |> response(204)
      assert key_names(target) == ["Laptop"]
    end
  end

  describe "POST /api/auth/password_reset" do
    test "returns 204 and emails a reset link for a known email", %{conn: conn} do
      generate(user_with_password(email: "reset-known@example.com"))
      # Clear the registration confirmation email
      assert_email_sent()

      conn = post(conn, "/api/auth/password_reset", %{"email" => "reset-known@example.com"})

      assert conn.status == 204
      refute_email_sent()
      Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.to == [{"", "reset-known@example.com"}] and
          email.subject == "Reset your password"
      end)
    end

    test "returns 204 and sends no email for an unknown email", %{conn: conn} do
      conn = post(conn, "/api/auth/password_reset", %{"email" => "nobody-reset@example.com"})

      assert conn.status == 204
      refute_email_sent()
    end

    test "returns 204 when email param is missing", %{conn: conn} do
      conn = post(conn, "/api/auth/password_reset", %{})

      assert conn.status == 204
      refute_email_sent()
    end
  end

  defp keys_of(user) do
    Huddlz.Accounts.ApiKey
    |> Ash.Query.filter(user_id == ^user.id)
    |> Ash.read!(authorize?: false)
  end

  defp key_names(user), do: user |> keys_of() |> Enum.map(& &1.name) |> Enum.sort()
end
