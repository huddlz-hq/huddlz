defmodule Huddlz.Communities.ChatEvents do
  @moduledoc """
  Tells open chats to load again when someone who wrote in them is suspended, let back
  in or reported, because their messages can go and come back with that.
  """

  @behaviour Ash.Notifier

  alias Huddlz.Accounts.{AccountReport, User}
  alias Huddlz.Communities.HuddlMessage

  require Ash.Query

  @impl true
  def requires_original_data?(_resource, _action), do: false

  @impl true
  def notify(%{resource: User, action: %{name: name}, data: user})
      when name in [:suspend, :restore],
      do: reload_chats(user.id)

  def notify(%{resource: AccountReport, action: %{name: name}, data: report})
      when name in [:report, :reopen],
      do: reload_chats(report.reported_user_id)

  def notify(_notification), do: :ok

  @doc "Tells every chat the person wrote in to load again."
  def reload_chats(user_id) do
    HuddlMessage
    |> Ash.Query.filter(author_id == ^user_id)
    |> Ash.Query.distinct(:huddl_id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(
      &Phoenix.PubSub.broadcast(
        Huddlz.PubSub,
        "huddl:#{&1.huddl_id}",
        {:chat_changed, &1.huddl_id}
      )
    )
  end
end
