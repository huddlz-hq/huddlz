defmodule HuddlzWeb.GraphqlSocketTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator
  import Phoenix.ChannelTest, except: [socket: 0]

  alias AshAuthentication.Info
  alias AshAuthentication.Strategy.Password
  alias Huddlz.Accounts
  alias Huddlz.Accounts.{Confirmation, Token, User}
  alias HuddlzWeb.GraphqlSocket

  @endpoint HuddlzWeb.Endpoint

  describe "connect/3" do
    test "connects with actor: nil when no token provided" do
      assert {:ok, socket} = GraphqlSocket.connect(%{}, socket(), %{})

      assert socket.assigns.absinthe.opts[:context][:actor] == nil
    end

    test "connects with authenticated user when valid token provided" do
      user = generate(user(role: :user))

      {:ok, token, _claims} =
        AshAuthentication.Jwt.token_for_user(user, %{}, domain: Huddlz.Accounts)

      assert {:ok, socket} = GraphqlSocket.connect(%{"token" => token}, socket(), %{})

      %{id: actor_id} = socket.assigns.absinthe.opts[:context][:actor]
      assert actor_id == user.id
    end

    test "connects with actor: nil when invalid token provided" do
      assert {:ok, socket} =
               GraphqlSocket.connect(%{"token" => "invalid.jwt.token"}, socket(), %{})

      assert socket.assigns.absinthe.opts[:context][:actor] == nil
    end
  end

  # The socket takes what the HTTP GraphQL endpoint takes as a bearer token:
  # a stored sign-in token. A token minted for one purpose is not a sign-in.
  describe "a token minted for something else" do
    test "connects with actor: nil when the token names no person a subject could be" do
      header = Base.url_encode64(~s({"alg":"HS256","typ":"JWT"}), padding: false)
      claims = Base.url_encode64(~s({"sub":123}), padding: false)

      assert {:ok, socket} =
               GraphqlSocket.connect(%{"token" => "#{header}.#{claims}.unsigned"}, socket(), %{})

      assert socket.assigns.absinthe.opts[:context][:actor] == nil
    end

    test "a confirmation link does not sign anyone in" do
      person = generate(user(role: :user))
      {:ok, link} = Confirmation.mint(person)

      assert me(link) == nil
    end

    test "a confirmation link discarded by confirming does not sign anyone in" do
      person = generate(user(role: :user))
      {:ok, link} = Confirmation.mint(person)
      :ok = Confirmation.discard_links(person)

      assert me(link) == nil
    end

    test "a password reset link does not sign anyone in" do
      person = generate(user(role: :user))
      {:ok, link} = Password.reset_token_for(Info.strategy!(User, :password), person)

      assert me(link) == nil
    end

    test "the short-lived token the sign-in page exchanges does not sign anyone in" do
      person =
        generate(user_with_password()) |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

      {:ok, signed_in} =
        User
        |> Ash.Query.for_read(
          :sign_in_with_password,
          %{email: person.email, password: "Password123!"},
          context: %{token_type: :sign_in, private: %{ash_authentication?: true}}
        )
        |> Ash.read_one(authorize?: false)

      assert me(signed_in.__metadata__.token) == nil
    end
  end

  test "a session whose stored token is gone stops working on the next document" do
    person = generate(user(role: :user))
    channel = open_channel(person)

    ref = run_doc(channel, "{ me { id } }")
    assert_reply ref, :ok, %{data: %{"me" => %{"id" => _}}}, 0

    Huddlz.Repo.delete_all(Token)

    ref = run_doc(channel, "{ me { id } }")
    assert_reply ref, :ok, %{data: %{"me" => nil}}, 0
  end

  test "suspension disconnects the transport and refuses mutations on an existing channel" do
    person = generate(user(role: :user))
    admin = generate(user(role: :admin))
    channel = open_channel(person)
    topic = channel.id

    # connect/2 made this process the transport, subscribed to the socket id,
    # and the suspension broadcasts before it returns.
    Accounts.suspend_user!(person, "Spam", actor: admin)
    assert_received %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}

    ref =
      run_doc(channel, """
      mutation {
        updateDisplayName(id: "#{person.id}", input: {displayName: "Still here"}) {
          result { id }
          errors { message }
        }
      }
      """)

    assert_reply ref,
                 :ok,
                 %{data: %{"updateDisplayName" => %{"result" => nil, "errors" => errors}}},
                 0

    assert errors != []
  end

  test "restoration before the next document cannot revive a revoked connection" do
    person = generate(user(role: :user))
    admin = generate(user(role: :admin))
    channel = open_channel(person)

    suspended = Accounts.suspend_user!(person, "Mistaken report", actor: admin)
    restored = Accounts.restore_user!(suspended, actor: admin)

    old_ref = run_doc(channel, "{ me { id } }")
    assert_reply old_ref, :ok, %{data: %{"me" => nil}}, 0

    new_ref = restored |> open_channel() |> run_doc("{ me { id } }")
    assert_reply new_ref, :ok, %{data: %{"me" => %{"id" => id}}}, 0
    assert id == person.id
  end

  defp open_channel(%User{} = user) do
    {:ok, token, _} = AshAuthentication.Jwt.token_for_user(user, %{}, domain: Accounts)
    open_channel(token)
  end

  defp open_channel(token) when is_binary(token) do
    {:ok, socket} = connect(GraphqlSocket, %{"token" => token})
    {:ok, _, channel} = subscribe_and_join(socket, "__absinthe__:control")
    channel
  end

  # Who the API says is asking, over a connection opened with this token.
  defp me(token) do
    ref = token |> open_channel() |> run_doc("{ me { id } }")
    assert_reply ref, :ok, %{data: %{"me" => me}}, 0
    me
  end

  # The channel replies from inside handle_in, so once it has answered a
  # later system message the reply is already in this process's mailbox.
  defp run_doc(channel, query) do
    ref = push(channel, "doc", %{"query" => query})
    _ = :sys.get_state(channel.channel_pid, :infinity)
    ref
  end

  defp socket do
    %Phoenix.Socket{
      transport: :websocket,
      endpoint: HuddlzWeb.Endpoint,
      assigns: %{}
    }
  end
end
