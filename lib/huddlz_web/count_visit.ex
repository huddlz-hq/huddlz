defmodule HuddlzWeb.CountVisit do
  @moduledoc """
  Counts visits to Outside and Discover, and the huddlz opened and RSVPd to
  from there, so that the two can be compared (`Huddlz.Outside.Usage`).

      on_mount {HuddlzWeb.CountVisit, :outside}

  goes after the hook that loads the person. On a huddl's page, `:huddl` finds
  out which of the two the visitor came from.

  Crawlers never connect, so they don't count, and neither do administrators:
  with few visitors, staff looking at their own page would be most of them.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias Huddlz.Accounts.User
  alias Huddlz.Outside

  require Logger

  @pages %{"/outside" => :outside, "/discover" => :discover}

  def on_mount(page, _params, session, socket) when page in [:outside, :discover] do
    if first_mount?(socket),
      do: count(&Outside.mark_visit/3, page, visitor(socket, session), socket)

    {:cont, socket}
  end

  def on_mount(:huddl, _params, session, socket) do
    came_from =
      case connected?(socket) && page_before(socket) do
        page when page in [:outside, :discover] ->
          visitor = visitor(socket, session)
          if first_mount?(socket), do: count(&Outside.mark_opened/3, page, visitor, socket)
          {page, visitor}

        _elsewhere ->
          nil
      end

    {:cont, assign(socket, :came_from, came_from)}
  end

  @doc "Counts an RSVP for the page the visitor came from, if it was one of the two."
  def rsvped(%{assigns: %{came_from: {page, visitor}}} = socket),
    do: count(&Outside.mark_rsvped/3, page, visitor, socket)

  def rsvped(_socket), do: :ok

  defp count(_mark, _page, nil, _socket), do: :ok

  defp count(mark, page, visitor, socket) do
    with {:error, error} <- mark.(page, visitor, actor: socket.assigns[:current_user]),
         do: Logger.warning("could not count a visit: #{Exception.message(error)}")

    :ok
  end

  # A page that reconnects is not somebody coming back.
  defp first_mount?(socket),
    do: connected?(socket) and match?(%{"_mounts" => 0}, get_connect_params(socket))

  defp page_before(socket) do
    case get_connect_params(socket) do
      %{"_live_referer" => url} when is_binary(url) -> @pages[URI.parse(url).path]
      _none -> nil
    end
  end

  # Nobody while an administrator looks, as themselves or as someone else. A
  # visitor who isn't signed in is whoever holds this browser session, as a
  # code that says nothing tomorrow.
  defp visitor(%{assigns: %{current_user: %User{role: :admin}}}, _session), do: nil

  defp visitor(%{assigns: %{current_user: %User{__metadata__: %{impersonation: %{}}}}}, _session),
    do: nil

  defp visitor(%{assigns: %{current_user: %User{id: id}}}, _session), do: id

  defp visitor(_socket, %{"_csrf_token" => token}) do
    key = HuddlzWeb.Endpoint.config(:secret_key_base)

    :hmac
    |> :crypto.mac(:sha256, key, [Date.to_iso8601(Date.utc_today()), token])
    |> Base.url_encode64(padding: false)
  end

  defp visitor(_socket, _session), do: nil
end
