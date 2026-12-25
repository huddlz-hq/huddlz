defmodule HuddlzWeb.ImpersonationControllerTest do
  use HuddlzWeb.ConnCase, async: false
  @moduletag :impersonation_controller

  import Phoenix.LiveViewTest,
    only: [assert_redirect: 3, live: 1, live: 2, live_redirect: 2, has_element?: 3]

  alias AshAuthentication.TokenResource.Actions, as: Tokens
  alias Huddlz.Accounts.Token
  alias Huddlz.Admin.Impersonation
  alias Huddlz.Admin.Impersonation.Expire
  alias HuddlzWeb.ApiCase

  setup do
    %{admin: generate(user(role: :admin)), target: generate(user())}
  end

  test "direct requests refuse nonadmins, self targets, and admin targets", ctx do
    other_admin = generate(user(role: :admin))

    for {actor, target} <- [
          {ctx.target, ctx.admin},
          {ctx.admin, ctx.admin},
          {ctx.admin, other_admin}
        ] do
      conn = build_conn() |> login(actor) |> post(~p"/admin/impersonations/#{target.id}")
      assert redirected_to(conn) in ["/agenda", "/admin/users"]
      refute get_session(conn, :impersonation_id)
    end

    assert [] == Ash.read!(Impersonation, authorize?: false)
  end

  test "stopping restores the original token and ends the record", ctx do
    conn = build_conn() |> login(ctx.admin)
    original_token = get_session(conn, :user_token)
    conn = post(conn, ~p"/admin/impersonations/#{ctx.target.id}")
    id = get_session(conn, :impersonation_id)
    assert id
    refute get_session(conn, :user_token) == original_token
    target_token = get_session(conn, :user_token)

    conn = conn |> recycle() |> delete(~p"/admin/impersonations/current")
    assert redirected_to(conn) == "/admin/users"
    assert get_session(conn, :user_token) == original_token
    assert Tokens.token_revoked?(Token, target_token)
    refute get_session(conn, :impersonator_token)
    refute get_session(conn, :impersonation_id)
    assert Ash.get!(Impersonation, id, authorize?: false).ended_at
  end

  describe "a session whose impersonation no longer resolves" do
    setup ctx do
      conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
      %{conn: conn, id: get_session(conn, :impersonation_id)}
    end

    for credential <- [:user_token, :impersonator_token] do
      test "discovering a revoked #{credential} closes only its own viewing", ctx do
        other =
          build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")

        assert :ok = Tokens.revoke(Token, get_session(ctx.conn, unquote(credential)))
        response = ctx.conn |> recycle() |> get(~p"/help")
        refute response.assigns.current_user
        assert Ash.get!(Impersonation, ctx.id, actor: ctx.admin).ended_at
        assert Tokens.token_revoked?(Token, get_session(ctx.conn, :user_token))
        assert get(recycle(other), ~p"/help").assigns.current_user.id == ctx.target.id
      end
    end

    test "the sweep closes expired and revoked viewings without another visit", ctx do
      start = fn ->
        build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
      end

      expired = start.()

      expired_record =
        Ash.get!(Impersonation, get_session(expired, :impersonation_id), actor: ctx.admin)

      token = Ash.get!(Token, expired_record.viewing_jti, authorize?: false)
      Ash.Seed.update!(token, %{expires_at: DateTime.add(DateTime.utc_now(), -60, :second)})

      revoked = start.()
      :ok = Tokens.revoke(Token, get_session(revoked, :impersonator_token))
      revoked_id = get_session(revoked, :impersonation_id)

      legacy = Huddlz.Admin.start_impersonation!(ctx.target.id, actor: ctx.admin)
      Ash.Seed.update!(legacy, %{started_at: DateTime.add(DateTime.utc_now(), -365, :day)})

      assert :ok = Expire.perform(%Oban.Job{})

      for id <- [expired_record.id, revoked_id, legacy.id] do
        assert Ash.get!(Impersonation, id, actor: ctx.admin).ended_at
      end

      ended_at = Ash.get!(Impersonation, expired_record.id, actor: ctx.admin).ended_at
      assert :ok = Expire.perform(%Oban.Job{})
      assert Ash.get!(Impersonation, expired_record.id, actor: ctx.admin).ended_at == ended_at
      refute Ash.get!(Impersonation, ctx.id, actor: ctx.admin).ended_at
    end

    test "a connected mount discovers the administrator's dead session", ctx do
      page = get(recycle(ctx.conn), ~p"/profile")
      assert :ok = Tokens.revoke(Token, get_session(ctx.conn, :impersonator_token))
      assert {:error, {:redirect, %{to: path}}} = live(page)
      assert path =~ "/sign-in"
      assert Ash.get!(Impersonation, ctx.id, actor: ctx.admin).ended_at
    end

    test "a page left open ends with the viewing's day", ctx do
      almost_a_day_ago = DateTime.utc_now() |> DateTime.add(-1, :day) |> DateTime.add(3, :second)

      Impersonation
      |> Ash.get!(ctx.id, actor: ctx.admin)
      |> Ash.Seed.update!(%{started_at: almost_a_day_ago})

      {:ok, view, _html} = ctx.conn |> recycle() |> live(~p"/profile")

      assert_redirect(view, ~p"/agenda", 10_000)
      assert redirected_to(ctx.conn |> recycle() |> get(~p"/agenda")) =~ "/sign-in"
      assert Ash.get!(Impersonation, ctx.id, actor: ctx.admin).ended_at
    end

    for party <- [:admin, :target] do
      test "a password change by the #{party} ends the viewing", ctx do
        person = Map.fetch!(ctx, unquote(party))

        Ash.update!(
          person,
          %{password: "New password 123!", password_confirmation: "New password 123!"},
          action: :set_password,
          actor: person
        )

        response = ctx.conn |> recycle() |> get(~p"/help")
        refute response.assigns.current_user
        assert Ash.get!(Impersonation, ctx.id, actor: ctx.admin).ended_at
      end
    end

    test "suspending the viewed account closes the audit record", ctx do
      Huddlz.Accounts.suspend_user!(ctx.target, "Under review", actor: ctx.admin)
      response = ctx.conn |> recycle() |> get(~p"/help")
      refute response.assigns.current_user
      assert Ash.get!(Impersonation, ctx.id, actor: ctx.admin).ended_at
    end

    test "older browser viewings close when their saved sign-in is revoked", ctx do
      for bound? <- [false, true] do
        record = Huddlz.Admin.start_impersonation!(ctx.target.id, actor: ctx.admin)

        claims =
          if bound?,
            do: %{"purpose" => "impersonation", "impersonation_id" => record.id},
            else: %{}

        {:ok, token, _} = AshAuthentication.Jwt.token_for_user(ctx.target, claims)
        admin = build_conn() |> login(ctx.admin)
        saved = get_session(admin, :user_token)

        browser =
          admin
          |> put_session(:impersonation_id, record.id)
          |> put_session(:impersonator_token, saved)
          |> put_session(:user_token, token)

        active = get(browser, ~p"/help")
        assert active.assigns.current_user.id == ctx.target.id

        :ok = Tokens.revoke(Token, saved)
        refute get(recycle(active), ~p"/help").assigns.current_user
        assert Ash.get!(Impersonation, record.id, actor: ctx.admin).ended_at
      end
    end

    test "demotion closes the viewing and revokes its token on a fresh request", ctx do
      token = get_session(ctx.conn, :user_token)
      reviewer = generate(user(role: :admin))
      Huddlz.Accounts.update_role!(ctx.admin, :user, actor: reviewer)

      response = ctx.conn |> recycle() |> get(~p"/help")
      refute response.assigns.current_user
      refute get_session(response, :impersonator_token)
      assert Tokens.token_revoked?(Token, token)
      assert Ash.get!(Impersonation, ctx.id, actor: reviewer).ended_at
    end

    test "is nobody's sign-in on the next request", ctx do
      target_token = get_session(ctx.conn, :user_token)
      admin_token = get_session(ctx.conn, :impersonator_token)
      end_elsewhere(ctx)

      conn = ctx.conn |> recycle() |> get(~p"/help")
      refute conn.assigns[:current_user]
      assert Tokens.token_revoked?(Token, target_token)
      # The administrator's own sign-in is not ended from here.
      refute Tokens.token_revoked?(Token, admin_token)

      conn = conn |> recycle() |> get(~p"/profile/api-keys")
      assert redirected_to(conn) =~ "/sign-in"
    end

    test "leaves a signed-out visitor free to read public pages", ctx do
      target_token = get_session(ctx.conn, :user_token)
      end_elsewhere(ctx)
      Tokens.revoke(Token, target_token)

      # The viewing's token is dead; the session still names the viewing.
      for path <- [
            ~p"/help",
            ~p"/sign-in",
            ~p"/confirm_new_user/link",
            ~p"/reset",
            ~p"/reset/link"
          ] do
        assert {:ok, view, _html} = ctx.conn |> recycle() |> live(path)
        GenServer.stop(view.pid)
      end

      assert redirected_to(ctx.conn |> recycle() |> get(~p"/profile/api-keys")) =~ "/sign-in"
    end

    test "leaves the restored sign-in alone when a request was already on its way at the stop",
         ctx do
      admin_token = get_session(ctx.conn, :impersonator_token)
      stopped = ctx.conn |> recycle() |> delete(~p"/admin/impersonations/current")
      assert get_session(stopped, :user_token) == admin_token

      # Sent before the stop, so it still carries the viewing's cookie.
      late = ctx.conn |> recycle() |> get(~p"/help")
      refute late.assigns[:current_user]
      refute Tokens.token_revoked?(Token, admin_token)

      conn = stopped |> recycle() |> get(~p"/admin/users")
      assert conn.assigns.current_user.id == ctx.admin.id
    end

    test "an ordinary sign-in is never revoked just because a viewing id remains", ctx do
      admin = build_conn() |> login(ctx.admin)
      token = get_session(admin, :user_token)
      end_elsewhere(ctx)

      for saved_token <- [nil, token] do
        response =
          admin
          |> put_session(:impersonation_id, ctx.id)
          |> put_session(:impersonator_token, saved_token)
          |> get(~p"/help")

        refute response.assigns[:current_user]
        refute Tokens.token_revoked?(Token, token)
      end
    end

    test "sends an open page to sign in when it moves on", ctx do
      {:ok, view, _html} = ctx.conn |> recycle() |> live(~p"/help")
      end_elsewhere(ctx)

      assert {:error, {:redirect, %{to: path}}} =
               live_redirect(view, to: ~p"/profile/api-keys")

      assert path =~ "/sign-in"
    end

    # Both callbacks have already loaded the same active viewing. Apply them
    # in each order so timing never depends on a scheduler or a sleep.
    for finalizer <- [:sign_out, :sign_in] do
      @finalizer finalizer
      test "stopping first preserves the administrator's sign-in across #{@finalizer}", ctx do
        viewing = loaded_viewing(ctx)
        admin_token = get_session(viewing, :impersonator_token)
        stopped = HuddlzWeb.ImpersonationController.delete(viewing, %{})
        assert get_session(stopped, :user_token) == admin_token

        finished = finish_authentication(@finalizer, viewing)
        refute get_session(finished, :impersonation_id)
        refute get_session(finished, :impersonator_token)
        assert {:ok, _, _} = AshAuthentication.Jwt.verify(admin_token, Huddlz.Accounts.User)
      end

      test "#{@finalizer} finishing first prevents a later stop from restoring a sign-in", ctx do
        viewing = loaded_viewing(ctx)
        admin_token = get_session(viewing, :impersonator_token)
        finished = finish_authentication(@finalizer, viewing)

        stopped = HuddlzWeb.ImpersonationController.delete(viewing, %{})
        refute get_session(stopped, :user_token)
        refute get_session(stopped, :impersonator_token)
        refute get_session(stopped, :impersonation_id)
        assert Tokens.token_revoked?(Token, admin_token)
        assert Tokens.token_revoked?(Token, get_session(viewing, :user_token))
        refute get_session(finished, :impersonation_id)
      end
    end

    defp loaded_viewing(ctx) do
      build_conn()
      |> init_test_session(get_session(ctx.conn))
      |> Phoenix.Controller.fetch_flash([])
      |> Plug.Conn.assign(:current_user, ctx.target)
      |> HuddlzWeb.BrowserSession.call([])
    end

    defp finish_authentication(:sign_out, conn) do
      finished = HuddlzWeb.AuthController.sign_out(conn, %{})
      refute get_session(finished, :user_token)
      finished
    end

    defp finish_authentication(:sign_in, conn) do
      user = generate(user())
      {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
      user = Ash.Resource.put_metadata(user, :token, token)
      finished = HuddlzWeb.AuthController.success(conn, {:password, :sign_in}, user, token)
      assert get_session(finished, :user_token) == token
      finished
    end

    defp end_elsewhere(ctx) do
      Impersonation
      |> Ash.get!(ctx.id, authorize?: false)
      |> Huddlz.Admin.stop_impersonation!(actor: ctx.admin)
    end
  end

  test "a viewing credential requires its own active browser session", ctx do
    conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
    session = get_session(conn)
    another = Huddlz.Admin.start_impersonation!(ctx.target.id, actor: ctx.admin)
    page = get(recycle(conn), ~p"/agenda")

    for _connection <- 1..2 do
      assert {:ok, view, _html} = live(page)
      assert has_element?(view, "button", "Stop viewing as #{ctx.target.display_name}")
      GenServer.stop(view.pid)
    end

    for id <- [nil, another.id] do
      request = build_conn() |> init_test_session(Map.put(session, "impersonation_id", id))
      response = get(request, ~p"/agenda")
      assert redirected_to(response) =~ "/sign-in"
    end

    # A page that does not exist treats the visitor as signed out too.
    for id <- [nil, another.id] do
      request = build_conn() |> init_test_session(Map.put(session, "impersonation_id", id))
      response = get(request, "/no-such-page")
      assert html_response(response, 404)
      refute response.assigns[:current_user]
      refute response.resp_body =~ "Back to your agenda"
    end

    record = Ash.get!(Impersonation, session["impersonation_id"], authorize?: false)
    Huddlz.Admin.stop_impersonation!(record, actor: ctx.admin)
    assert redirected_to(get(recycle(conn), ~p"/agenda")) =~ "/sign-in"
    assert {:error, {:redirect, %{to: path}}} = live(page)
    assert path =~ "/sign-in"
  end

  test "signing out clears both identities and stops impersonation", ctx do
    conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
    id = get_session(conn, :impersonation_id)
    conn = conn |> recycle() |> delete(~p"/sign-out")
    refute get_session(conn, :user_token)
    refute get_session(conn, :impersonator_token)
    refute get_session(conn, :impersonation_id)
    assert Ash.get!(Impersonation, id, authorize?: false).ended_at
  end

  test "confirming another account finalizes impersonation before replacing the identity", ctx do
    other = generate(user_with_password())
    confirmation_token = other.__metadata__.confirmation_token

    conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
    id = get_session(conn, :impersonation_id)
    target_token = get_session(conn, :user_token)
    admin_token = get_session(conn, :impersonator_token)
    topic = get_session(conn, :live_socket_id)
    HuddlzWeb.Endpoint.subscribe(topic)

    conn =
      conn
      |> recycle()
      |> post(~p"/auth/user/confirm_new_user", user: %{confirm: confirmation_token})

    assert conn.assigns.current_user.id == other.id
    assert Ash.get!(Impersonation, id, authorize?: false).ended_at
    refute get_session(conn, :impersonation_id)
    refute get_session(conn, :impersonator_token)
    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}

    for token <- [target_token, admin_token] do
      assert Tokens.token_revoked?(Token, token)
    end

    replacement_token = get_session(conn, :user_token)

    refute Tokens.token_revoked?(
             Token,
             replacement_token
           )

    conn = conn |> recycle() |> delete(~p"/sign-out")
    refute get_session(conn, :user_token)
    assert Ash.get!(Impersonation, id, authorize?: false).ended_at

    assert Tokens.token_revoked?(
             Token,
             replacement_token
           )
  end

  test "failed authentication keeps the current impersonation open", ctx do
    conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
    id = get_session(conn, :impersonation_id)
    target_token = get_session(conn, :user_token)
    admin_token = get_session(conn, :impersonator_token)

    conn =
      conn
      |> recycle()
      |> post(~p"/auth/user/confirm_new_user", user: %{confirm: "invalid"})

    assert redirected_to(conn) == "/sign-in"
    assert get_session(conn, :impersonation_id) == id
    assert get_session(conn, :user_token) == target_token
    assert get_session(conn, :impersonator_token) == admin_token
    refute Ash.get!(Impersonation, id, authorize?: false).ended_at

    for token <- [target_token, admin_token] do
      refute Tokens.token_revoked?(Token, token)
    end
  end

  test "bearer authentication keeps its own identity during browser impersonation", ctx do
    group = generate(group(actor: ctx.target, is_public: false))
    conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")

    result =
      conn
      |> recycle()
      |> ApiCase.authenticated_conn(ctx.admin)
      |> ApiCase.gql_post("{ listGroups { results { id } } }")
      |> json_response(200)

    assert result["data"]["listGroups"]["results"] == []

    result =
      conn
      |> recycle()
      |> ApiCase.authenticated_conn(ctx.target)
      |> ApiCase.gql_post("{ listGroups { results { id } } }")
      |> json_response(200)

    assert result["data"]["listGroups"]["results"] == [%{"id" => group.id}]
  end

  test "session resolution only returns an active record for its target", ctx do
    record = Huddlz.Admin.start_impersonation!(ctx.target.id, actor: ctx.admin)

    assert {:ok, resolved} =
             Huddlz.Admin.resolve_impersonation_session(record.id, actor: ctx.target)

    assert resolved.id == record.id
    assert resolved.admin.id == ctx.admin.id
    assert resolved.user.id == ctx.target.id

    assert {:ok, nil} =
             Huddlz.Admin.resolve_impersonation_session(record.id, actor: ctx.admin)

    assert {:ok, nil} =
             Huddlz.Admin.resolve_impersonation_session(record.id, actor: generate(user()))

    assert {:error, _} = Huddlz.Admin.resolve_impersonation_session(record.id)

    Huddlz.Admin.stop_impersonation!(record, actor: ctx.admin)

    assert {:ok, nil} =
             Huddlz.Admin.resolve_impersonation_session(record.id, actor: ctx.target)
  end

  test "pages render without impersonation controls for an ended session", ctx do
    record = Huddlz.Admin.start_impersonation!(ctx.target.id, actor: ctx.admin)
    Huddlz.Admin.stop_impersonation!(record, actor: ctx.admin)

    assert_rejected_session_pages(ctx.target, record.id)
  end

  test "pages render without impersonation controls for a missing session", ctx do
    assert_rejected_session_pages(ctx.target, Ash.UUID.generate())
  end

  test "pages render without impersonation controls for another person's session", ctx do
    record = Huddlz.Admin.start_impersonation!(generate(user()).id, actor: ctx.admin)

    assert_rejected_session_pages(ctx.target, record.id)
  end

  test "an active impersonation cannot be nested", ctx do
    conn = build_conn() |> login(ctx.admin) |> post(~p"/admin/impersonations/#{ctx.target.id}")
    id = get_session(conn, :impersonation_id)
    conn = conn |> recycle() |> post(~p"/admin/impersonations/#{ctx.admin.id}")
    assert redirected_to(conn) == "/agenda"
    assert get_session(conn, :impersonation_id) == id
    assert length(Ash.read!(Impersonation, authorize?: false)) == 1
  end

  defp assert_rejected_session_pages(user, id) do
    token = Huddlz.Notifications.unsubscribe_token(user, :rsvp_received)

    build_conn()
    |> login(user)
    |> put_session(:impersonation_id, id)
    |> visit("/help")
    |> assert_has("h1", text: "Help")
    |> refute_has("[role='region'][aria-label='Impersonation']")
    |> visit("/unsubscribe/#{token}")
    |> assert_has("h1", text: "Confirm unsubscribe")
    |> refute_has("[role='region'][aria-label='Impersonation']")
  end
end
