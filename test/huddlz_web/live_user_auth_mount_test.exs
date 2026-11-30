defmodule HuddlzWeb.LiveUserAuthMountTest do
  @moduledoc """
  A page starts listening for changes to its person's access as it connects.
  The account was loaded a moment earlier, so a change that commits in
  between must not go unheard: once listening, the page checks that what it
  loaded still stands.
  """
  use HuddlzWeb.ConnCase, async: true

  alias AshAuthentication.TokenResource.Actions, as: Tokens
  alias Huddlz.Accounts
  alias Huddlz.Accounts.Token
  alias HuddlzWeb.LiveUserAuth

  # A connected page whose account has been loaded from its session.
  defp connecting(user, view, action) do
    %Phoenix.LiveView.Socket{
      transport_pid: self(),
      router: HuddlzWeb.Router,
      view: view,
      assigns: %{__changed__: %{}, flash: %{}, current_user: user, live_action: action}
    }
  end

  defp session_for(user) do
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user, %{}, domain: Accounts)
    %{"user_token" => token}
  end

  test "a session that ended as the page connected sends the page round again" do
    user = generate(user())
    session = session_for(user)
    :ok = Tokens.revoke(Token, session["user_token"])

    assert {:halt, %{redirected: {:redirect, %{to: "/profile"}}}} =
             LiveUserAuth.on_mount(
               :app,
               %{},
               session,
               connecting(user, HuddlzWeb.ProfileLive, :index)
             )
  end

  test "an account suspended as the page connected is sent round again" do
    user = generate(user())
    admin = generate(user(role: :admin))
    session = session_for(user)
    Accounts.suspend_user!(user, "testing", actor: admin)

    assert {:halt, %{redirected: {:redirect, %{to: "/profile"}}}} =
             LiveUserAuth.on_mount(
               :app,
               %{},
               session,
               connecting(user, HuddlzWeb.ProfileLive, :index)
             )
  end

  test "the sign-out page leaves a signed-out visitor's page as it was" do
    visitor = %Phoenix.LiveView.Socket{
      transport_pid: self(),
      router: HuddlzWeb.Router,
      assigns: %{__changed__: %{}, flash: %{}, current_user: nil}
    }

    assert {:cont, socket} = LiveUserAuth.on_mount(:identified_app, %{}, %{}, visitor)
    refute Map.has_key?(socket.assigns, :body_class)
  end

  test "an administrator demoted as the page connected is sent round again" do
    admin = generate(user(role: :admin))
    other_admin = generate(user(role: :admin))
    session = session_for(admin)
    Accounts.update_role!(admin, :user, actor: other_admin)

    assert {:halt, %{redirected: {:redirect, %{to: "/admin/users"}}}} =
             LiveUserAuth.on_mount(
               :app,
               %{},
               session,
               connecting(admin, HuddlzWeb.AdminLive.Users, :index)
             )
  end
end
