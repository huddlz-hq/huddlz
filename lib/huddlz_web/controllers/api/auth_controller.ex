defmodule HuddlzWeb.Api.AuthController do
  use HuddlzWeb, :controller

  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshAuthentication.TokenResource
  alias AshRateLimiter.LimitExceeded
  alias Huddlz.Accounts
  alias Huddlz.Accounts.{ApiKey, Token, User}

  def register(conn, params) do
    User
    |> Ash.Changeset.for_create(:register_with_password, params)
    |> Ash.create()
    |> case do
      {:ok, user} ->
        conn
        |> put_status(:created)
        |> json(%{token: Ash.Resource.get_metadata(user, :token), user: serialize_self(user)})

      {:error, error} ->
        case rate_limit_error(error) do
          nil ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{errors: format_errors(error)})

          limit_exceeded ->
            too_many_requests(conn, limit_exceeded)
        end
    end
  end

  def sign_in(conn, params) do
    User
    |> Ash.Query.for_read(:sign_in_with_password, params)
    |> Ash.read_one()
    |> case do
      {:ok, %User{suspended_at: %DateTime{}} = user} ->
        TokenResource.Actions.revoke(Token, Ash.Resource.get_metadata(user, :token))

        conn
        |> put_status(:forbidden)
        |> json(%{error: "This account is suspended"})

      {:ok, %User{} = user} ->
        json(conn, %{token: Ash.Resource.get_metadata(user, :token), user: serialize_self(user)})

      {:error, error} ->
        case rate_limit_error(error) do
          nil -> invalid_credentials(conn)
          limit_exceeded -> too_many_requests(conn, limit_exceeded)
        end

      _ ->
        invalid_credentials(conn)
    end
  end

  def me(conn, _params) do
    case conn.assigns[:current_user] do
      %User{} = user ->
        json(conn, %{user: serialize_self(user)})

      _ ->
        conn
        |> put_status(:unauthorized)
        |> json(%{error: "Authentication required"})
    end
  end

  def sign_out(conn, _params) do
    with %User{} <- conn.assigns[:current_user],
         [bearer] <- get_req_header(conn, "authorization"),
         "Bearer " <> token <- bearer,
         :ok <- TokenResource.Actions.revoke(Token, token) do
      send_resp(conn, :no_content, "")
    else
      _ ->
        conn
        |> put_status(:unauthorized)
        |> json(%{error: "Authentication required"})
    end
  end

  def delete_account(conn, params) do
    case conn.assigns[:current_user] do
      %User{} = user -> destroy_account(conn, user, Map.get(params, "password"))
      _ -> auth_required(conn)
    end
  end

  defp destroy_account(conn, _user, password) when not is_binary(password) or password == "" do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{
      errors: [%{field: "password", message: "Enter your password to delete your account."}]
    })
  end

  defp destroy_account(conn, user, password) do
    case Accounts.delete_account(user, password, actor: user) do
      {:ok, _user} ->
        send_resp(conn, :no_content, "")

      {:error, error} ->
        handle_delete_account_error(conn, error)
    end
  end

  defp handle_delete_account_error(conn, error) do
    case rate_limit_error(error) do
      %AshRateLimiter.LimitExceeded{} = limit_exceeded ->
        too_many_requests(conn, limit_exceeded)

      nil ->
        respond_delete_account_error(conn, error)
    end
  end

  defp respond_delete_account_error(conn, %Ash.Error.Forbidden{} = error) do
    if authentication_failed?(error) do
      conn
      |> put_status(:unprocessable_entity)
      |> json(%{errors: [%{field: "password", message: "That password isn't right."}]})
    else
      conn
      |> put_status(:forbidden)
      |> json(%{error: "You can't delete this account"})
    end
  end

  defp respond_delete_account_error(conn, error) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{errors: format_errors(error)})
  end

  defp authentication_failed?(%{errors: errors}),
    do: Enum.any?(errors, &match?(%AuthenticationFailed{}, &1))

  def password_reset(conn, params) do
    result =
      case Map.get(params, "email") do
        email when is_binary(email) and email != "" ->
          User
          |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: email})
          |> Ash.run_action()

        _ ->
          :ok
      end

    # Always 204 so the response can't be used to probe which emails exist — except
    # when rate limited, where a 429 is purely a function of request volume.
    case result do
      {:error, error} ->
        case rate_limit_error(error) do
          nil -> send_resp(conn, :no_content, "")
          limit_exceeded -> too_many_requests(conn, limit_exceeded)
        end

      _ ->
        send_resp(conn, :no_content, "")
    end
  end

  @api_key_default_days 30

  def create_api_key(conn, params) do
    with %User{} = user <- conn.assigns[:current_user] || :unauthorized,
         {:ok, expires_at} <-
           ApiKey.Expiry.from_days(Map.get(params, "expires_in_days", @api_key_default_days)) do
      ApiKey
      |> Ash.Changeset.for_create(:create, %{name: params["name"], expires_at: expires_at},
        actor: user
      )
      |> Ash.create()
      |> case do
        {:ok, record} ->
          conn
          |> put_status(:created)
          |> json(
            record
            |> serialize_api_key()
            |> Map.put(:key, record.__metadata__.plaintext_api_key)
          )

        {:error, error} ->
          key_management_error(conn, user, error, &unprocessable(&1, error))
      end
    else
      :unauthorized ->
        auth_required(conn)

      {:error, message} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: [%{field: "expires_in_days", message: message}]})
    end
  end

  def list_api_keys(conn, _params) do
    case conn.assigns[:current_user] do
      %User{} = user -> list_keys(conn, user)
      _ -> auth_required(conn)
    end
  end

  defp list_keys(conn, user) do
    case ApiKey |> Ash.Query.sort(inserted_at: :desc_nils_last) |> Ash.read(actor: user) do
      {:ok, keys} ->
        json(conn, %{api_keys: Enum.map(keys, &serialize_api_key/1)})

      {:error, error} ->
        key_management_error(conn, user, error, fn _conn -> raise error end)
    end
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

  def delete_api_key(conn, %{"id" => id}) do
    case conn.assigns[:current_user] do
      %User{} = user -> destroy_api_key(conn, user, id)
      _ -> auth_required(conn)
    end
  end

  defp destroy_api_key(conn, user, id) do
    with {:ok, record} <- Ash.get(ApiKey, id, actor: user),
         :ok <- Ash.destroy(record, actor: user) do
      send_resp(conn, :no_content, "")
    else
      {:error, error} -> key_management_error(conn, user, error, &not_found/1)
    end
  end

  # The ApiKey policies refuse every key-management action to a request that
  # signed in with an API key; say why instead of a bare "forbidden". Any
  # other failure keeps the response it always had.
  defp key_management_error(
         conn,
         %User{__metadata__: %{using_api_key?: true}},
         %Ash.Error.Forbidden{},
         _otherwise
       ) do
    conn
    |> put_status(:forbidden)
    |> json(%{error: "Sign in to manage API keys. An API key can't create, list or revoke keys."})
  end

  defp key_management_error(conn, _user, _error, otherwise), do: otherwise.(conn)

  defp unprocessable(conn, error) do
    conn
    |> put_status(:unprocessable_entity)
    |> json(%{errors: format_errors(error)})
  end

  defp auth_required(conn) do
    conn
    |> put_status(:unauthorized)
    |> json(%{error: "Authentication required"})
  end

  defp invalid_credentials(conn) do
    conn
    |> put_status(:unauthorized)
    |> json(%{error: "Invalid email or password"})
  end

  # Walk the Ash error tree for a rate-limit error, which arrives wrapped in the
  # usual Forbidden/Invalid classes.
  defp rate_limit_error(%LimitExceeded{} = error), do: error

  defp rate_limit_error(%{errors: errors}) when is_list(errors),
    do: Enum.find_value(errors, &rate_limit_error/1)

  defp rate_limit_error(errors) when is_list(errors),
    do: Enum.find_value(errors, &rate_limit_error/1)

  defp rate_limit_error(_), do: nil

  # The limiter doesn't surface the exact wait, so advertise the full window (an
  # upper bound) as Retry-After.
  defp too_many_requests(conn, %LimitExceeded{per: per}) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(max(1, div(per, 1000))))
    |> put_status(:too_many_requests)
    |> json(%{error: "Too many requests. Please try again later."})
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> json(%{error: "Not found"})
  end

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
    Enum.map(errors, &format_one_error/1)
  end

  defp format_errors(error) do
    [%{message: Exception.message(error)}]
  end

  defp format_one_error(error) do
    %{
      field: error |> Map.get(:field) |> stringify_field(),
      message: Exception.message(error)
    }
  end

  defp stringify_field(nil), do: nil
  defp stringify_field(field) when is_atom(field), do: Atom.to_string(field)
  defp stringify_field(field), do: to_string(field)
end
