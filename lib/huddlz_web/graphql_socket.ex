defmodule HuddlzWeb.GraphqlSocket do
  use Phoenix.Socket

  use Absinthe.Phoenix.Socket,
    schema: HuddlzWeb.GraphqlSchema

  alias AshAuthentication.Plug.Helpers, as: BearerAuth
  alias Huddlz.Accounts.User

  defmodule Session do
    @moduledoc false
    # Lives in the socket's state, which a crash report prints.
    @derive {Inspect, except: [:token]}
    defstruct [:token]
  end

  @impl true
  def connect(params, socket, _connect_info) do
    context =
      with token when is_binary(token) <- params["token"],
           %User{} = user <- signed_in(token) do
        %{actor: user, graphql_session: %Session{token: token}}
      else
        _ -> %{actor: nil}
      end

    {:ok, Absinthe.Phoenix.Socket.put_options(socket, context: context)}
  end

  @impl true
  def id(%{assigns: %{absinthe: %{opts: opts}}}) do
    case opts[:context][:actor] do
      %User{id: id} -> "graphql_users:#{id}"
      _ -> nil
    end
  end

  def id(_socket), do: nil

  # A channel outlives the request that authenticated it. Authenticate every
  # document again, including before a disconnect lands.
  def refresh_context(%{actor: %User{}, graphql_session: %Session{token: token}} = context) do
    %{context | actor: signed_in(token)}
  end

  def refresh_context(context), do: context

  # The token is checked exactly as `Authorization: Bearer <token>` is on the
  # HTTP endpoint (`:load_from_bearer` in the router), so the socket takes a
  # stored, unrevoked sign-in token and nothing minted for another purpose.
  defp signed_in(token) do
    with true <- names_a_subject?(token),
         %User{suspended_at: nil} = user <- bearer_user(token) do
      user
    else
      _ -> nil
    end
  end

  defp bearer_user(token) do
    conn =
      %Plug.Conn{}
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> token)
      |> BearerAuth.retrieve_from_bearer(:huddlz)

    conn.assigns[:current_user]
  end

  # The library reads a token's subject before verifying it, and raises on one
  # that is not a string. A token like that signs nobody in.
  defp names_a_subject?(token) do
    match?({:ok, %{"sub" => subject}} when is_binary(subject), AshAuthentication.Jwt.peek(token))
  end
end
