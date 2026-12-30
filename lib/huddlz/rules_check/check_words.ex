defmodule Huddlz.RulesCheck.CheckWords do
  @moduledoc """
  Has a writer's words read before the action that would show them to anyone.

  The action needs a `:send_as_is` argument, which says the writer has seen that
  the words could be read badly and wants them to go out anyway, and `:check_said`
  and `:check_rule` attributes to keep what the check made of words that went out.

  Options:

    * `:attribute` - the attribute holding the words
    * `:place` - where they're written, as in `Huddlz.RulesCheck.check/2`
    * `:source` - `{:huddl | :group, attribute}`, the page staff are pointed to
      when words are held

  Words that don't go out are kept nowhere, except those held for staff. The check
  runs before the transaction, because reading takes seconds and nothing should
  wait on a database connection meanwhile. So anything it depends on, like the
  writer still being an organizer, has to be checked again after it.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.RateLimit
  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.NotSent

  @an_hour :timer.hours(1)
  @readings_an_hour 30

  @impl true
  def change(changeset, opts, %{actor: actor}),
    do: Changeset.before_transaction(changeset, &check(&1, opts, actor))

  defp check(%{valid?: false} = changeset, _opts, _actor), do: changeset

  defp check(changeset, opts, actor) do
    with :ok <- agreed(actor),
         :ok <- available(),
         :ok <- within_limit(actor) do
      words = Changeset.get_attribute(changeset, opts[:attribute])
      decide(RulesCheck.check(words, opts[:place]), changeset, opts, actor)
    else
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  # Asked of the database: someone can take their agreement back in one tab and
  # write in another.
  defp agreed(%User{id: id}) do
    if User.agreed_to_rules_check?(Accounts.get_user!(id, authorize?: false)),
      do: :ok,
      else: {:error, NotSent.exception(reason: :not_agreed)}
  end

  defp agreed(_nobody), do: {:error, NotSent.exception(reason: :not_agreed)}

  defp available do
    if RulesCheck.configured?(),
      do: :ok,
      else: {:error, NotSent.exception(reason: :unavailable)}
  end

  defp within_limit(%{id: id}) do
    case RateLimit.hit("rules_check:#{id}", @an_hour, @readings_an_hour) do
      {:allow, _count} -> :ok
      {:deny, wait} -> {:error, NotSent.exception(reason: :too_many, retry_after_ms: wait)}
    end
  end

  defp decide(%{verdict: :send}, changeset, _opts, _actor), do: note(changeset, :send, nil)

  defp decide(%{verdict: :later}, changeset, _opts, _actor),
    do: Changeset.add_error(changeset, NotSent.exception(reason: :unavailable))

  defp decide(%{verdict: :alert} = found, changeset, opts, actor) do
    hold(changeset, found, opts, actor)
    not_sent(changeset, :held, found)
  end

  defp decide(%{verdict: verdict} = found, changeset, _opts, _actor) do
    cond do
      verdict == :block and RulesCheck.blocks?() -> not_sent(changeset, :blocked, found)
      Changeset.get_argument(changeset, :send_as_is) -> note(changeset, verdict, found.rule)
      true -> not_sent(changeset, :ask, found)
    end
  end

  defp not_sent(changeset, reason, %{rule: rule, quote: quote}) do
    Changeset.add_error(
      changeset,
      NotSent.exception(reason: reason, rule: rule, quote: quote)
    )
  end

  defp note(changeset, said, rule),
    do: Changeset.force_change_attributes(changeset, %{check_said: said, check_rule: rule})

  # Sending the same words again changes nothing for staff who haven't looked yet.
  defp hold(changeset, found, opts, actor) do
    {type, id} = opts[:source]
    words = Changeset.get_attribute(changeset, opts[:attribute])

    if Accounts.words_still_held!(actor.id, words, authorize?: false) == [] do
      Accounts.hold_words!(
        %{
          reported_user_id: actor.id,
          held_words: words,
          held_as: found.rule,
          source_type: type,
          source_id: Changeset.get_attribute(changeset, id)
        },
        authorize?: false
      )
    end
  end
end
