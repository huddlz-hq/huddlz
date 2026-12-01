defmodule HuddlzWeb.RequestPath do
  @moduledoc "Keeps capability URLs out of endpoint logs and static error pages."

  @token_roots ~w(reset confirm_new_user email-change unsubscribe)

  def token_route(%{path_info: [root, second | rest]}) do
    case URI.decode(root) do
      root when root in @token_roots ->
        "/" <> root <> "/:token"

      "invitations" ->
        if URI.decode(second) == "email" and rest != [], do: "/invitations/email/:token"

      _ ->
        nil
    end
  end

  def token_route(_conn), do: nil

  # Plug.Telemetry publishes the start synchronously. Only its logging copy
  # gets the template. The router and before-send callbacks see the real URL.
  def init(opts), do: Plug.Telemetry.init(opts)

  def call(conn, opts) do
    path = token_route(conn) || conn.request_path
    instrumented = Plug.Telemetry.call(%{conn | request_path: path}, opts)
    %{instrumented | request_path: conn.request_path}
  end
end
