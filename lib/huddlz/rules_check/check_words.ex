defmodule Huddlz.RulesCheck.CheckWords do
  @moduledoc """
  Has a writer's words read before the action that would show them to anyone.

  The action needs a `:send_as_is` argument, which says the writer has seen that
  the words could be read badly and wants them to go out anyway.

  Options:

    * `:attribute` - the attribute holding the words
    * `:place` - where they're written, as in `Huddlz.RulesCheck.check/2`
    * `:source` - `{:huddl | :group, attribute}`, the page staff are pointed to
      when words are held

  Words that don't go out are kept nowhere, except those held for staff. Held words
  don't go out later either, until staff have looked at them.

  The check runs before the transaction, because reading takes seconds and nothing
  should wait on a database connection meanwhile. Inside the transaction it asks again
  whether the writer may write. Anything else that can change in those seconds, like
  the writer still being an organizer, is for the action to ask again.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Ash.Error.Forbidden
  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.NotSent

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    changeset
    |> Changeset.before_transaction(&check(&1, opts, actor))
    |> Changeset.before_action(&check_writer(&1, opts, actor))
  end

  defp check(changeset, opts, actor) do
    words = Changeset.get_attribute(changeset, opts[:attribute])

    with %{valid?: true} = changeset <- check_writer(changeset, opts, actor),
         [] <- Accounts.words_still_held!(actor.id, words, authorize?: false) do
      words |> RulesCheck.check(opts[:place]) |> decide(changeset, opts, actor)
    else
      [report | _] -> not_sent(changeset, opts, :held, %{rule: report.held_as, quote: nil})
      changeset -> changeset
    end
  end

  # Asked of the database: someone can take their agreement back in one tab and
  # write in another.
  defp check_writer(changeset, opts, actor) do
    writer = Accounts.get_user!(actor.id, authorize?: false)

    cond do
      User.suspended?(writer) or User.deleted?(writer) ->
        Changeset.add_error(changeset, Forbidden.exception([]))

      User.agreed_to_rules_check?(writer) ->
        changeset

      true ->
        not_sent(changeset, opts, :not_agreed)
    end
  end

  defp decide(%{verdict: :send}, changeset, _opts, _actor), do: changeset

  defp decide(%{verdict: :later}, changeset, opts, _actor),
    do: not_sent(changeset, opts, :unavailable)

  defp decide(%{verdict: :block} = found, changeset, opts, _actor),
    do: not_sent(changeset, opts, :blocked, found)

  defp decide(%{verdict: :ask} = found, changeset, opts, _actor) do
    if Changeset.get_argument(changeset, :send_as_is),
      do: changeset,
      else: not_sent(changeset, opts, :ask, found)
  end

  defp decide(%{verdict: :alert} = found, changeset, opts, actor) do
    {type, id} = opts[:source]

    Accounts.hold_words!(
      %{
        reported_user_id: actor.id,
        held_words: Changeset.get_attribute(changeset, opts[:attribute]),
        held_as: found.rule,
        source_type: type,
        source_id: Changeset.get_attribute(changeset, id)
      },
      authorize?: false
    )

    not_sent(changeset, opts, :held, found)
  end

  defp not_sent(changeset, opts, reason, found \\ %{rule: nil, quote: nil}) do
    Changeset.add_error(
      changeset,
      NotSent.exception(
        field: opts[:attribute],
        reason: reason,
        rule: found.rule,
        quote: found.quote
      )
    )
  end
end
