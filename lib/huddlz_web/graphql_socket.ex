defmodule HuddlzWeb.GraphqlSocket do
  use Phoenix.Socket

  use Absinthe.Phoenix.Socket,
    schema: HuddlzWeb.GraphqlSchema

  alias AshAuthentication.Plug.Helpers, as: BearerAuth
  alias AshAuthentication.TokenResource.Actions, as: Tokens
  alias Huddlz.Accounts.{Token, User}

  @impl true
  def connect(params, socket, _connect_info) do
    context =
      with token when is_binary(token) <- params["token"],
           # The bearer loader uses the subject to select the resource before verification.
           {:ok, %{"sub" => subject}} when is_binary(subject) <- AshAuthentication.Jwt.peek(token),
           %{current_user: %User{suspended_at: nil} = user, current_user_token_record: record} <-
             bearer_assigns(token) do
        %{
          actor: user,
          graphql_session: %{jti: record.jti, expires_at: DateTime.to_unix(record.expires_at)}
        }
      else
        _ -> %{actor: nil}
      end

    {:ok, Absinthe.Phoenix.Socket.put_options(socket, context: context)}
  end

  defp bearer_assigns(token) do
    conn =
      %Plug.Conn{}
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
      |> BearerAuth.retrieve_from_bearer(:huddlz)

    conn.assigns
  end

  @impl true
  def id(%{assigns: %{absinthe: %{opts: opts}}}) do
    case opts[:context][:actor] do
      %User{id: id} -> "graphql_users:#{id}"
      _ -> nil
    end
  end

  def id(_socket), do: nil

  # A channel outlives the request that authenticated it. Check the credential
  # and current account on every document, including before a disconnect lands.
  def refresh_context(%{actor: %User{id: id}, graphql_session: session} = context) do
    actor =
      with true <- session.expires_at > System.system_time(:second),
           true <- Tokens.valid_jti?(Token, session.jti),
           {:ok, %User{suspended_at: nil} = user} <- Ash.get(User, id, authorize?: false) do
        user
      else
        _ -> nil
      end

    %{context | actor: actor}
  end

  def refresh_context(context), do: context
end
