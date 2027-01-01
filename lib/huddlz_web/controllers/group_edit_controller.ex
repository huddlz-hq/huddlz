defmodule HuddlzWeb.GroupEditController do
  @moduledoc "Sends the address the group editor used to have on to the group's settings."
  use HuddlzWeb, :controller

  def show(conn, %{"slug" => slug}), do: redirect(conn, to: ~p"/organize/#{slug}/settings")
end
