defmodule HuddlzWeb.Api.AuthController do
  use HuddlzWeb, :controller

  alias AshAuthentication.Checks.UsingApiKey
  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshAuthentication.TokenResource
  alias AshRateLimiter.LimitExceeded
  alias Huddlz.Accounts
  alias Huddlz.Accounts.{ApiKey, Token, User}

  plug :require_sign_in_to_manage_keys
       when action in [:create_api_key, :list_api_keys, :delete_api_key]

  plug :require_user when action not in [:register, :sign_in, :password_reset]

  def register(conn, params) do
    User
    |> Ash.Changeset.for_create(:register_with_password, params,
      context: %{remote_ip: conn.remote_ip, from_app?: true}
    )
    |> Ash.create()
    |> case do
      {:ok, user} ->
        conn
        |> put_status(:created)
        |> json(%{token: Ash.Resource.get_metadata(user, :token), user: serialize_self(user)})

      {:error, error} ->
        unless_rate_limited(conn, error, &unprocessable(&1, format_errors(error)))
    end
  end

  def sign_in(conn, params) do
    User
    |> Ash.Query.for_read(:sign_in_with_password, params)
    |> Ash.read_one()
    |> case do
      {:ok, %User{suspended_at: %DateTime{}} = user} ->
        TokenResource.Actions.revoke(Token, Ash.Resource.get_metadata(user, :token))

        refuse(conn, :forbidden, "This account is suspended")

      {:ok, %User{} = user} ->
        json(conn, %{token: Ash.Resource.get_metadata(user, :token), user: serialize_self(user)})

      {:error, error} ->
        unless_rate_limited(conn, error, &invalid_credentials/1)

      _ ->
        invalid_credentials(conn)
    end
  end

  def me(conn, _params), do: json(conn, %{user: serialize_self(conn.assigns.current_user)})

  def sign_out(conn, _params) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         :ok <- TokenResource.Actions.revoke(Token, token) do
      send_resp(conn, :no_content, "")
    else
      _ -> auth_required(conn)
    end
  end

  def delete_account(%{assigns: %{current_user: user}} = conn, %{"password" => password})
      when is_binary(password) and password != "" do
    case Accounts.delete_account(user, password, actor: user) do
      {:ok, _user} -> send_resp(conn, :no_content, "")
      {:error, error} -> unless_rate_limited(conn, error, &delete_account_refused(&1, error))
    end
  end

  def delete_account(conn, _params),
    do: unprocessable(conn, "password", "Enter your password to delete your account.")

  defp delete_account_refused(conn, %Ash.Error.Forbidden{} = error) do
    if authentication_failed?(error),
      do: unprocessable(conn, "password", "That password isn't right."),
      else: refuse(conn, :forbidden, "You can't delete this account")
  end

  defp delete_account_refused(conn, error), do: unprocessable(conn, format_errors(error))

  defp authentication_failed?(%{errors: errors}),
    do: Enum.any?(errors, &match?(%AuthenticationFailed{}, &1))

  # Always 204 so the response can't be used to probe which emails exist — except
  # when rate limited, where a 429 is purely a function of request volume.
  def password_reset(conn, %{"email" => email}) when is_binary(email) and email != "" do
    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: email})
    |> Ash.run_action()
    |> case do
      {:error, error} -> unless_rate_limited(conn, error, &send_resp(&1, :no_content, ""))
      _ -> send_resp(conn, :no_content, "")
    end
  end

  def password_reset(conn, _params), do: send_resp(conn, :no_content, "")

  # The ApiKey policies refuse key management to a request that authenticated
  # with an API key. Answer before the request is read, so the refusal is the
  # same whatever it sent.
  defp require_sign_in_to_manage_keys(conn, _opts) do
    if UsingApiKey.match?(conn.assigns[:current_user], %{}, []) do
      conn
      |> refuse(
        :forbidden,
        "Sign in to manage API keys. An API key can't create, list or revoke keys."
      )
      |> halt()
    else
      conn
    end
  end

  defp require_user(%{assigns: %{current_user: %User{}}} = conn, _opts), do: conn
  defp require_user(conn, _opts), do: conn |> auth_required() |> halt()

  @api_key_default_days 30

  def create_api_key(conn, params) do
    with {:ok, expires_at} <-
           ApiKey.Expiry.from_days(Map.get(params, "expires_in_days", @api_key_default_days)),
         {:ok, record} <-
           ApiKey
           |> Ash.Changeset.for_create(:create, %{name: params["name"], expires_at: expires_at},
             actor: conn.assigns.current_user
           )
           |> Ash.create() do
      conn
      |> put_status(:created)
      |> json(
        record
        |> serialize_api_key()
        |> Map.put(:key, record.__metadata__.plaintext_api_key)
      )
    else
      {:error, message} when is_binary(message) ->
        unprocessable(conn, "expires_in_days", message)

      {:error, error} ->
        unprocessable(conn, format_errors(error))
    end
  end

  def list_api_keys(conn, _params) do
    keys =
      ApiKey
      |> Ash.Query.sort(inserted_at: :desc_nils_last)
      |> Ash.read!(actor: conn.assigns.current_user)

    json(conn, %{api_keys: Enum.map(keys, &serialize_api_key/1)})
  end

  defp serialize_api_key(record) do
    %{
      id: record.id,
      name: record.name,
      created_at: record.inserted_at,
      expires_at: record.expires_at,
      last_used_at: record.last_used_at,
      valid: DateTime.after?(record.expires_at, DateTime.utc_now())
    }
  end

  def delete_api_key(%{assigns: %{current_user: user}} = conn, %{"id" => id}) do
    with {:ok, record} <- Ash.get(ApiKey, id, actor: user),
         :ok <- Ash.destroy(record, actor: user) do
      send_resp(conn, :no_content, "")
    else
      _ -> refuse(conn, :not_found, "Not found")
    end
  end

  defp auth_required(conn), do: refuse(conn, :unauthorized, "Authentication required")
  defp invalid_credentials(conn), do: refuse(conn, :unauthorized, "Invalid email or password")

  defp refuse(conn, status, message),
    do: conn |> put_status(status) |> json(%{error: message})

  defp unprocessable(conn, field, message),
    do: unprocessable(conn, [%{field: field, message: message}])

  defp unprocessable(conn, errors),
    do: conn |> put_status(:unprocessable_entity) |> json(%{errors: errors})

  # The limiter doesn't surface the exact wait, so advertise the full window (an
  # upper bound) as Retry-After.
  defp unless_rate_limited(conn, error, respond) do
    case rate_limit_error(error) do
      nil ->
        respond.(conn)

      %LimitExceeded{per: per} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(max(1, div(per, 1000))))
        |> refuse(:too_many_requests, "Too many requests. Please try again later.")
    end
  end

  # Walk the Ash error tree for a rate-limit error, which arrives wrapped in the
  # usual Forbidden/Invalid classes.
  defp rate_limit_error(%LimitExceeded{} = error), do: error

  defp rate_limit_error(%{errors: errors}) when is_list(errors),
    do: Enum.find_value(errors, &rate_limit_error/1)

  defp rate_limit_error(errors) when is_list(errors),
    do: Enum.find_value(errors, &rate_limit_error/1)

  defp rate_limit_error(_), do: nil

  defp serialize_self(user) do
    user = Ash.load!(user, [:current_profile_picture_url], actor: user)

    %{
      id: user.id,
      email: to_string(user.email),
      display_name: user.display_name,
      avatar_url: avatar_url(user)
    }
  end

  defp avatar_url(user) do
    case HuddlzWeb.Avatar.picture_url(user) do
      nil ->
        nil

      url ->
        HuddlzWeb.Endpoint.url()
        |> URI.merge(url)
        |> URI.to_string()
    end
  end

  defp format_errors(%Ash.Error.Invalid{errors: errors}) do
    Enum.map(errors, fn error ->
      field = Map.get(error, :field)
      %{field: field && to_string(field), message: Exception.message(error)}
    end)
  end

  defp format_errors(error), do: [%{message: Exception.message(error)}]
end
