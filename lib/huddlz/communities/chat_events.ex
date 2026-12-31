defmodule Huddlz.Communities.ChatEvents do
  @moduledoc """
  Tells open chats to load again when someone who wrote in them is suspended or let
  back in, because their messages go and come back with them.
  """

  @behaviour Ash.Notifier

  alias Huddlz.Communities.HuddlMessage

  require Ash.Query

  @impl true
  def requires_original_data?(_resource, _action), do: false

  @impl true
  def notify(%Ash.Notifier.Notification{action: %{name: name}, data: %{id: user_id}})
      when name in [:suspend, :restore] do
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

  def notify(_notification), do: :ok
end
