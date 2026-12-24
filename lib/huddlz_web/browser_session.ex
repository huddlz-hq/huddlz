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
    session = get_session(conn)
    # The authentication plug removes a dead token before we get the request.
    session = Map.put_new(session, "user_token", conn.private[:session_token_before_load])

    case identity(conn.assigns[:current_user], session) do
      {:inactive_viewing, token} ->
        :ok = revoke(token)

        conn
        |> disconnect_live_views()
        |> clear_viewing()
        |> assign(:current_user, nil)

      {user, _record} ->
        assign(conn, :current_user, user)
    end
  end

  def start_viewing(admin, user, admin_token) do
    {:ok, %{"jti" => admin_jti}} = Jwt.peek(admin_token)
    viewing_jti = Ash.UUID.generate()

    Ash.transact([Impersonation, Token], fn ->
      with {:ok, record} <-
             Admin.start_impersonation(
               user.id,
               %{viewing_jti: viewing_jti, admin_jti: admin_jti},
               actor: admin
             ),
           claims = %{
             "purpose" => @viewing_purpose,
             "impersonation_id" => record.id,
             "jti" => viewing_jti
           },
           {:ok, token, _claims} <-
             Jwt.token_for_user(user, claims, domain: Accounts, token_lifetime: {1, :days}) do
        {record, token}
      else
        :error -> {:error, :token_not_issued}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  def resolve(user, session) do
    case identity(user, session) do
      {:inactive_viewing, token} ->
        :ok = revoke(token)
        {nil, nil}

      resolved ->
        resolved
    end
  end

  defp identity(%User{} = user, %{"user_token" => token} = session) do
    id = session["impersonation_id"]

    # AshAuthentication already verified this session token and loaded its user.
    # A viewing credential also requires its own active troubleshooting record.
    case peek(token) do
      {:ok, %{"purpose" => @viewing_purpose, "impersonation_id" => ^id}} when is_binary(id) ->
        active_viewing(user, id, token, session["impersonator_token"])

      {:ok, %{"purpose" => @viewing_purpose}} ->
        {nil, nil}

      {:ok, _claims} when is_binary(id) ->
        # Legacy viewings kept the administrator's sign-in alongside the viewing token.
        viewing_token =
          case session["impersonator_token"] do
            saved when is_binary(saved) and saved != token -> token
            _ -> nil
          end

        active_viewing(user, id, viewing_token, session["impersonator_token"])

      {:ok, _claims} ->
        {user, nil}

      _ ->
        {nil, nil}
    end
  end

  defp identity(nil, %{"impersonation_id" => id} = session) when is_binary(id) do
    # A failed session load cannot supply an actor. This lookup can only
    # retire an open record whose own credentials have ended.
    case Ash.get(Impersonation, id, load: [:credentials_active, :admin, :user], authorize?: false) do
      {:ok, %Impersonation{ended_at: nil, viewing_jti: nil} = legacy} ->
        bound_credentials?(legacy, session["user_token"], session["impersonator_token"])

      {:ok, %Impersonation{ended_at: nil, credentials_active: false}} ->
        Impersonation.close_if_open!(id)

      _ ->
        :ok
    end

    {:inactive_viewing, nil}
  end

  defp identity(user, _session), do: {user, nil}

  defp active_viewing(user, id, token, admin_token) do
    case Admin.resolve_impersonation_session(id, actor: user) do
      {:ok, %Impersonation{} = record} ->
        if bound_credentials?(record, token, admin_token) do
          {Ash.Resource.put_metadata(user, :impersonation, record), record}
        else
          {:inactive_viewing, token}
        end

      _ ->
        {:inactive_viewing, token}
    end
  end

  # The resolver checks the stored credentials together with the record and
  # both accounts. The signed browser session must carry that exact pair.
  defp bound_credentials?(%Impersonation{viewing_jti: nil} = record, token, admin_token) do
    user_subject = AshAuthentication.user_to_subject(record.user)
    admin_subject = AshAuthentication.user_to_subject(record.admin)

    with {:ok, %{"sub" => ^user_subject} = claims} <- peek(token),
         true <- Map.get(claims, "impersonation_id", record.id) == record.id,
         {:ok, %{"sub" => ^admin_subject}} <- peek(admin_token) do
      if legacy_sign_in?(token) and legacy_sign_in?(admin_token) do
        true
      else
        Impersonation.close_if_open!(record.id)
        false
      end
    else
      _ -> false
    end
  end

  defp bound_credentials?(record, token, admin_token) do
    with {:ok, %{"jti" => viewing_jti}} <- peek(token),
         {:ok, %{"jti" => admin_jti}} <- peek(admin_token) do
      viewing_jti == record.viewing_jti and admin_jti == record.admin_jti
    else
      _ -> false
    end
  end

  defp legacy_sign_in?(token) do
    with {:ok, %{"jti" => jti}, _} <- Jwt.verify(token, User),
         {:ok, [_]} <- Tokens.get_token(Token, %{jti: jti, purpose: "user"}) do
      true
    else
      _ -> false
    end
  end

  defp peek(token) when is_binary(token), do: Jwt.peek(token)
  defp peek(_token), do: :error

  @doc "End an active viewing before sign-out or reauthentication."
  def finalize_impersonation(conn) do
    {_status, conn} = finish_viewing(conn, :discard)
    conn
  end

  @doc "Restore the administrator only when this request closes the viewing."
  def restore_impersonator(conn) do
    admin_token = get_session(conn, :impersonator_token)

    case finish_viewing(conn, :restore) do
      {:closed, conn} when is_binary(admin_token) ->
        {:ok,
         conn
         |> put_session(:user_token, admin_token)
         |> put_session(:live_socket_id, live_socket_id(admin_token))}

      {_status, conn} ->
        {:inactive, conn}
    end
  end

  defp finish_viewing(conn, disposition) do
    case get_session(conn, :impersonation_id) do
      id when is_binary(id) ->
        status = close_viewing(conn.assigns[:current_user], id, conn, disposition)
        {status, conn |> disconnect_live_views() |> clear_viewing()}

      _ ->
        {:inactive, conn}
    end
  end

  # Both requests can have loaded this record while it was active. Only the
  # one that stamps the still-open record may dispose of its saved sign-in.
  defp close_viewing(
         %User{__metadata__: %{impersonation: %Impersonation{id: id} = record}},
         id,
         conn,
         disposition
       ) do
    discarded_token = if disposition == :discard, do: get_session(conn, :impersonator_token)

    result =
      Ash.transact([Impersonation, Token], fn ->
        with {:ok, _record} <- Admin.stop_impersonation(record, actor: record.admin),
             :ok <- revoke(get_session(conn, :user_token)) do
          revoke(discarded_token)
        end
      end)

    case result do
      {:ok, :ok} -> :closed
      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> :inactive
      {:error, error} -> raise error
    end
  end

  defp close_viewing(_user, _id, _conn, _disposition), do: :inactive

  defp clear_viewing(conn) do
    conn
    |> delete_session(:impersonation_id)
    |> delete_session(:impersonator_token)
    |> delete_session(:user_token)
    |> delete_session(:live_socket_id)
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
