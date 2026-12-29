defmodule HuddlzWeb.Prototype.KeepOut do
  @moduledoc "PROTOTYPE. Someone organizers kept out can't RSVP or join again."
  import Phoenix.LiveView

  alias Huddlz.Prototype
  alias Huddlz.Prototype.Messaging

  def on_mount(:default, _params, _session, socket) do
    if Prototype.on?(),
      do: {:cont, attach_hook(socket, :keep_out, :handle_event, &refuse/3)},
      else: {:cont, socket}
  end

  defp refuse(event, _params, socket) when event in ~w(rsvp join_waitlist join_group) do
    group = socket.assigns[:group] || socket.assigns.huddl.group
    user = socket.assigns.current_user

    if user && Messaging.kept_out?(group.id, user.id) do
      {:halt,
       put_flash(
         socket,
         :error,
         "You can't do that. The organizers have kept you out of this group."
       )}
    else
      {:cont, socket}
    end
  end

  defp refuse(_event, _params, socket), do: {:cont, socket}
end
