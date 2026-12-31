defmodule Huddlz.Accounts.User.Changes.TurnAwayBots do
  @moduledoc """
  Lets a sign-up through once `Huddlz.BotCheck` takes it for a person's.

  The iPhone app can't show the check, so its sign-ups say `from_app?: true` in the
  context and only count towards the limit on their network.

  Asks before the transaction, so nothing waits on a database connection meanwhile.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Huddlz.BotCheck

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_transaction(changeset, &check/1)

  defp check(%{context: %{from_app?: true}} = changeset), do: changeset

  defp check(changeset) do
    if not BotCheck.configured?() or
         BotCheck.person?(Changeset.get_argument(changeset, :bot_check)) do
      changeset
    else
      Changeset.add_error(changeset,
        field: :bot_check,
        message: "We couldn't tell that you're a person. Wait a moment, then try again."
      )
    end
  end
end
