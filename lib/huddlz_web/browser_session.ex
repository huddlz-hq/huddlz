defmodule HuddlzWeb.BrowserSession do
  @moduledoc "Browser identity metadata and LiveView session topics."
  import Plug.Conn

  alias AshAuthentication.Jwt
  alias AshAuthentication.TokenResource.Actions, as: Tokens
  alias Huddlz.Accounts
  alias Huddlz.Accounts.{Token, User}
  alias Huddlz.Admin
  alias Huddlz.Admin.Impersonation

  @viewing_purpose "impersonation"

  def init(opts), do: opts

  def call(conn, _opts) do
    case identity(conn.assigns[:current_user], get_session(conn)) do
      :inactive_viewing ->
        revoke(get_session(conn, :user_token))

        conn
        |> disconnect_live_views()
        |> clear_viewing()
        |> assign(:current_user, nil)

      {user, _record} ->
        assign(conn, :current_user, user)
    end
  end

  def viewing_token(user, %Impersonation{id: id}) do
    # Session loaders require a stored user token. Its signed purpose excludes
    # bearer authentication, and the record ID binds it to this viewing.
    claims = %{"purpose" => @viewing_purpose, "impersonation_id" => id}
    Jwt.token_for_user(user, claims, domain: Accounts)
  end

  def resolve(user, session) do
    case identity(user, session) do
      :inactive_viewing -> {nil, nil}
      resolved -> resolved
    end
  end

  defp identity(%User{} = user, %{"user_token" => token} = session) do
    id = session["impersonation_id"]

    # AshAuthentication already verified this session token and loaded its user.
    # A viewing credential also requires its own active troubleshooting record.
    case Jwt.peek(token) do
      {:ok, %{"purpose" => @viewing_purpose, "impersonation_id" => ^id}} when is_binary(id) ->
        active_viewing(user, id)

      {:ok, %{"purpose" => @viewing_purpose}} ->
        {nil, nil}

      {:ok, _claims} when is_binary(id) ->
        # Browser sessions started before viewing credentials were purpose-scoped.
        active_viewing(user, id)

      {:ok, _claims} ->
        {user, nil}

      _ ->
        {nil, nil}
    end
  end

  defp identity(user, _session), do: {user, nil}

  defp active_viewing(user, id) do
    case Admin.resolve_impersonation_session(id, actor: user) do
      {:ok, %Impersonation{} = record} ->
        {Ash.Resource.put_metadata(user, :impersonation, record), record}

      _ ->
        :inactive_viewing
    end
  end

  @doc "End impersonation and discard both saved identities before sign-out or reauthentication."
  def finalize_impersonation(conn) do
    case get_session(conn, :impersonation_id) do
      id when is_binary(id) ->
        stop_impersonation(id, conn.assigns[:current_user])

        revoke(get_session(conn, :user_token))
        revoke(get_session(conn, :impersonator_token))

        conn |> disconnect_live_views() |> clear_viewing()

      _ ->
        conn
    end
  end

  defp clear_viewing(conn) do
    conn
    |> delete_session(:impersonation_id)
    |> delete_session(:impersonator_token)
    |> delete_session(:user_token)
    |> delete_session(:live_socket_id)
  end

  defp stop_impersonation(id, user) do
    case Admin.resolve_impersonation_session(id, actor: user) do
      {:ok, %Impersonation{} = record} ->
        Admin.stop_impersonation!(record, actor: record.admin)

      _ ->
        :ok
    end
  end

  defp revoke(token) when is_binary(token), do: Tokens.revoke(Token, token)
  defp revoke(_token), do: :ok

  def disconnect_live_views(conn) do
    case get_session(conn, :live_socket_id) do
      topic when is_binary(topic) ->
        HuddlzWeb.Endpoint.broadcast(topic, "disconnect", %{})
        conn

      _ ->
        conn
    end
  end

  def live_socket_id(token), do: "users_sessions:#{Base.url_encode64(token)}"
end
