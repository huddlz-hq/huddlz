defmodule HuddlzWeb.Live.ErrorHelpers do
  @moduledoc """
  What LiveViews do when a record is missing or the visitor may not use it.
  """
  use HuddlzWeb, :verified_routes

  import Phoenix.LiveView

  alias HuddlzWeb.NotFoundError

  @doc "Sends the visitor to the list of groups, saying the one they asked for isn't there."
  def group_not_found(socket) do
    socket
    |> put_flash(:error, "Group not found")
    |> redirect(to: ~p"/discover?scope=groups")
  end

  @doc "Sends the visitor to `path`, saying what they may not do."
  def not_authorized(socket, action, path) do
    socket
    |> put_flash(:error, "You don't have permission to #{action}")
    |> redirect(to: path)
  end

  @doc """
  Checks authorization using Ash.can? and returns a standard result tuple.

  ## Examples

      authorize({group, :update_details}, user)
      # => :ok or {:error, :not_authorized}

      authorize({Huddl, :create, %{group_id: group.id}}, user)
      # => :ok or {:error, :not_authorized}
  """
  def authorize(action_tuple, actor) do
    if Ash.can?(action_tuple, actor), do: :ok, else: {:error, :not_authorized}
  end

  @doc "Whether an Ash read established that the record is missing or inaccessible."
  def unavailable?(%Ash.Error.Forbidden{}), do: true
  def unavailable?(%Ash.Error.Query.NotFound{}), do: true
  def unavailable?(%Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}), do: true
  def unavailable?(_error), do: false

  @doc """
  Raises a status-aware exception for a missing or inaccessible detail page.
  """
  def not_found!, do: raise(NotFoundError)
end
