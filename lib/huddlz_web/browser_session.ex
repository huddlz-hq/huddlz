defmodule HuddlzWeb.BrowserSession do
  @moduledoc "Browser identity metadata and LiveView session topics."
  import Plug.Conn

  alias AshAuthentication.TokenResource.Actions, as: Tokens
  alias Huddlz.Accounts.{Token, User}
  alias Huddlz.Admin
  alias Huddlz.Admin.Impersonation

  def init(opts), do: opts

  def call(conn, _opts) do
    case resolve(conn.assigns[:current_user], get_session(conn, :impersonation_id)) do
      {user, _record} ->
        assign(conn, :current_user, user)

      :stale ->
        conn
        |> end_stale_viewing()
        |> assign(:current_user, nil)
    end
  end

  # The viewing ended somewhere else. Its token is revoked and the session
  # emptied, but the administrator's own saved token is only dropped, never
  # revoked: when the viewing was stopped in this browser, that token is the
  # sign-in the stop has just restored, and a request already on its way with
  # the old cookie must not end it. With nobody loaded the viewing's token is
  # already dead, so the session is left as it is and no cookie is written
  # over the restored one.
  defp end_stale_viewing(%{assigns: %{current_user: %User{}}} = conn) do
    revoke(get_session(conn, :user_token))

    conn
    |> disconnect_live_views()
    |> delete_session(:impersonation_id)
    |> delete_session(:impersonator_token)
    |> delete_session(:user_token)
  end

  defp end_stale_viewing(conn), do: conn

  @doc """
  The session's person, marked with the impersonation the session carries.

  A session that names an impersonation which no longer resolves is `:stale`.
  Its token still identifies the person who was viewed, but the administrator
  holds it, so it is nobody's sign-in: callers end the session rather than
  treat it as that person's own.
  """
  def resolve(%User{} = user, id) when is_binary(id) do
    case Admin.resolve_impersonation_session(id, actor: user) do
      {:ok, %Impersonation{} = record} ->
        {Ash.Resource.put_metadata(user, :impersonation, record), record}

      _ ->
        :stale
    end
  end

  def resolve(_user, id) when is_binary(id), do: :stale
  def resolve(user, _id), do: {user, nil}

  @doc "End impersonation and discard both saved identities before sign-out or reauthentication."
  def finalize_impersonation(conn) do
    case get_session(conn, :impersonation_id) do
      id when is_binary(id) ->
        stop_impersonation(id, conn.assigns[:current_user])

        revoke(get_session(conn, :user_token))
        revoke(get_session(conn, :impersonator_token))

        conn
        |> delete_session(:impersonation_id)
        |> delete_session(:impersonator_token)
        |> delete_session(:user_token)

      _ ->
        conn
    end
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
