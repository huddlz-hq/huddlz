defmodule Huddlz.Test.Helpers.Authentication do
  @moduledoc """
  Test helper functions for user authentication in tests.
  """

  alias AshAuthentication.AddOn.Confirmation
  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  @spec login(Plug.Conn.t(), User.t()) :: Plug.Conn.t()
  def login(conn, user) do
    case AshAuthentication.Jwt.token_for_user(user, %{}, domain: Accounts) do
      {:ok, token, _claims} ->
        conn
        |> Phoenix.ConnTest.init_test_session(%{})
        |> Plug.Conn.put_session(:user_token, token)
        |> Plug.Conn.put_session(:live_socket_id, live_socket_id(token))

      :error ->
        raise "Failed to generate token for test user"
    end
  end

  @doc "The person as the API knows them: signed in, and carrying the session they came in on."
  @spec with_session(User.t()) :: User.t()
  def with_session(user) do
    {:ok, _token, %{"jti" => jti}} =
      AshAuthentication.Jwt.token_for_user(user, %{}, domain: Accounts)

    Ash.Resource.put_metadata(user, :session_id, jti)
  end

  @doc """
  Makes this test read sign-in tokens as if `seconds` had passed. The database
  keeps its own clock.
  """
  def pass_time(seconds) do
    Mimic.stub(Joken.CurrentTime.OS, :current_time, fn ->
      System.system_time(:second) + seconds
    end)
  end

  @doc "Follows the link in the email that asks someone to confirm their address."
  def confirm_address(user) do
    strategy = AshAuthentication.Info.strategy!(User, :confirm_new_user)
    changeset = Ash.Changeset.for_update(user, :confirm, %{email: user.email})
    {:ok, token} = Confirmation.confirmation_token(strategy, changeset, user)
    {:ok, _user} = AshAuthentication.Strategy.action(strategy, :confirm, %{"confirm" => token})
    :ok
  end

  def create_user(opts \\ []) do
    opts = Enum.into(opts, [])
    Huddlz.Generator.generate(Huddlz.Generator.user(opts))
  end

  defp live_socket_id(token), do: "users_sessions:#{Base.url_encode64(token)}"
end
