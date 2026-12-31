defmodule Huddlz.Accounts.Checks.ChatPaused do
  @moduledoc """
  Whether several people reported the actor, and huddlz staff have yet to decide.
  Asked afresh each time: the reports come in while the actor is signed in.
  """
  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the actor's chat is paused"

  @doc "Whether the person's chat is paused right now."
  def paused?(user), do: match?(user, %{}, [])

  @impl true
  def match?(%Huddlz.Accounts.User{} = actor, _context, _opts),
    do: Ash.load!(actor, :chat_paused, authorize?: false).chat_paused

  def match?(_actor, _context, _opts), do: false
end
