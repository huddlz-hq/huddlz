defmodule Huddlz.Notifications.Target do
  @moduledoc """
  Resolves an in-app notification's destination against current data and
  authorization.

  Notification copy is historical, but destinations are live: a referenced
  group or huddl may have been removed, or the recipient may no longer be
  allowed to see it. This module keeps that distinction explicit and only
  returns canonical paths rebuilt from records the current actor can read.
  """

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.JoinSource
  alias Huddlz.Notifications.Notification

  @type resolution :: {:available, String.t()} | :resolved | :none

  @spec resolve(Notification.t(), User.t()) :: resolution()
  def resolve(
        %Notification{trigger: "group_archived", payload: %{"group_slug" => slug}},
        %User{} = user
      ) do
    case Communities.get_visible_group_by_slug(slug, actor: user) do
      {:ok, %{slug: ^slug}} -> {:available, "/groups/#{slug}"}
      _ -> :resolved
    end
  end

  def resolve(%Notification{trigger: "group_archived"}, %User{}), do: :resolved

  def resolve(%Notification{source_url: nil}, %User{}), do: :none

  def resolve(
        %Notification{trigger: "group_invitation", payload: %{"invitation_id" => id}},
        %User{} = user
      )
      when is_binary(id) do
    case Communities.get_group_invitation_for_actor(id, actor: user) do
      {:ok, _invitation} -> {:available, "/invitations/#{id}"}
      _ -> :resolved
    end
  end

  def resolve(
        %Notification{trigger: "group_join_suggestion", payload: %{"group_slug" => slug}},
        %User{} = user
      )
      when is_binary(slug) do
    # The row names itself, so a join that follows it is counted for it.
    with {:available, path} <- group_target(slug, user) do
      {:available, JoinSource.tag(path, :join_suggestion_notification)}
    end
  end

  def resolve(%Notification{trigger: trigger, source_url: source_url}, %User{})
      when trigger in ["words_held", "account_reported"],
      do: {:available, source_url}

  # The notice is about the group's connection; the huddl is only what was
  # being posted when it stopped.
  def resolve(
        %Notification{trigger: "social_connection_stopped", payload: %{"group_slug" => slug}},
        %User{} = user
      )
      when is_binary(slug),
      do: group_target(slug, user)

  def resolve(
        %Notification{payload: %{"huddl_id" => huddl_id, "group_slug" => group_slug}} =
          notification,
        %User{} = user
      )
      when is_binary(huddl_id) and is_binary(group_slug) do
    case Communities.get_huddl(huddl_id, actor: user, load: [:group]) do
      {:ok, %{group: %{slug: ^group_slug}} = huddl} ->
        {:available, "/groups/#{group_slug}/huddlz/#{huddl.id}#{section(notification)}"}

      _ ->
        :resolved
    end
  end

  def resolve(
        %Notification{payload: %{"group_slug" => group_slug}},
        %User{} = user
      )
      when is_binary(group_slug),
      do: group_target(group_slug, user)

  def resolve(%Notification{source_url: source_url}, %User{})
      when source_url in ["/profile", "/profile/notifications", "/notifications", "/stickers"] do
    {:available, source_url}
  end

  def resolve(%Notification{}, %User{}), do: :resolved

  defp section(%{trigger: "chat_messages"}), do: "#huddl-chat"

  defp section(%{trigger: "message_reported", payload: %{"message_id" => id}}),
    do: "#message-#{id}"

  defp section(_notification), do: nil

  defp group_target(slug, user) do
    case Communities.get_by_slug(slug, actor: user) do
      {:ok, %{slug: ^slug}} -> {:available, "/groups/#{slug}"}
      _ -> :resolved
    end
  end
end
