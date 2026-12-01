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
  alias Phoenix.LiveView.Lifecycle

  # A connected page whose account has been loaded from its session.
  defp connecting(user, view, action) do
    %Phoenix.LiveView.Socket{
      transport_pid: self(),
      router: HuddlzWeb.Router,
      view: view,
      assigns: %{__changed__: %{}, flash: %{}, current_user: user, live_action: action},
      private: %{
        connect_params: %{},
        lifecycle: %Phoenix.LiveView.Lifecycle{},
        live_temp: %{},
        root_view: view
      }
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

  # A suspension ends the account's sessions, so it is a session that ended:
  # the fresh request is the one that tells the person why.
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

  # A role that changed as the page connected is not a reason to send the
  # page anywhere: it mounts where it is, address and fragment untouched, with
  # the role the account has now, and what follows decides on that.
  test "a role granted as the page connected is the role the page mounts with" do
    person = generate(user())
    admin = generate(user(role: :admin))
    session = session_for(person)
    Accounts.update_role!(person, :admin, actor: admin)

    assert {:cont, socket} =
             LiveUserAuth.on_mount(
               :app,
               %{},
               session,
               connecting(person, HuddlzWeb.ProfileLive, :index)
             )

    assert socket.assigns.current_user.role == :admin
    assert is_nil(socket.redirected)
  end

  test "an administrator demoted as the page connected mounts as who they are now" do
    admin = generate(user(role: :admin))
    other_admin = generate(user(role: :admin))
    session = session_for(admin)
    Accounts.update_role!(admin, :user, actor: other_admin)

    assert {:cont, socket} =
             LiveUserAuth.on_mount(
               :app,
               %{},
               session,
               connecting(admin, HuddlzWeb.AdminLive.Users, :index)
             )

    assert socket.assigns.current_user.role == :user

    # The admin gate turns them away once it sees the role as it stands.
    assert {:halt, %{redirected: {:redirect, %{to: "/agenda"}}}} =
             LiveUserAuth.on_mount(:admin_required, %{}, session, socket)
  end

  # Each admin page runs its own hooks in the order it declares them, and
  # then its own mount. The account was loaded as an administrator a moment
  # before the demotion committed: the page must be turned away before its
  # mount reads anything only an administrator may read.
  for view <- [HuddlzWeb.AdminLive, HuddlzWeb.AdminLive.Users, HuddlzWeb.AdminLive.Reports] do
    test "#{inspect(view)} turns away an administrator demoted as it connected" do
      view = unquote(view)
      admin = generate(user(role: :admin))
      other_admin = generate(user(role: :admin))
      session = session_for(admin)
      Accounts.update_role!(admin, :user, actor: other_admin)

      socket = connecting(admin, view, :index)
      socket = put_in(socket.private.lifecycle, view.__live__().lifecycle)

      assert {:halt, %{redirected: {:redirect, %{to: "/agenda"}}}} =
               mount_page(view, session, socket)
    end
  end

  defp mount_page(view, session, socket) do
    case Lifecycle.mount(%{}, session, socket) do
      {:cont, socket} -> view.mount(%{}, session, socket)
      halted -> halted
    end
  end
end
