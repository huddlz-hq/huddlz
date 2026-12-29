defmodule HuddlzWeb.Prototype.SwitchController do
  @moduledoc "PROTOTYPE. Signs you in as one of the made-up people, without a password."
  use HuddlzWeb, :controller

  import AshAuthentication.Plug.Helpers, only: [store_in_session: 2]

  alias Huddlz.Prototype
  alias Huddlz.Prototype.People
  alias HuddlzWeb.BrowserSession

  plug :only_in_the_prototype
  plug :wait_for_the_people

  def index(conn, _params), do: conn |> sign_in("sam") |> redirect(to: huddl_path())

  def as(conn, %{"key" => key}) do
    to = if key == "admin", do: ~p"/admin/reports", else: huddl_path()
    conn |> sign_in(key) |> redirect(to: to)
  end

  defp sign_in(conn, key) do
    %{user: user} = People.get(key)
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)

    conn
    |> BrowserSession.disconnect_live_views()
    |> store_in_session(Ash.Resource.put_metadata(user, :token, token))
    |> put_session(:live_socket_id, BrowserSession.live_socket_id(token))
  end

  defp huddl_path do
    huddl = People.huddl()
    ~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"
  end

  defp wait_for_the_people(conn, _opts) do
    if Process.whereis(Huddlz.Prototype.Messaging) do
      conn
    else
      conn |> put_resp_header("refresh", "1") |> send_resp(200, "Starting…") |> halt()
    end
  end

  defp only_in_the_prototype(conn, _opts),
    do: if(Prototype.on?(), do: conn, else: conn |> send_resp(404, "") |> halt())
end
