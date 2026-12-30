defmodule Huddlz.RulesCheck.CheckWords do
  @moduledoc """
  Has a writer's words read before the action that would show them to anyone.

  The action needs a `:send_as_is` argument, which says the writer has seen that
  the words could be read badly and wants them to go out anyway, and `:check_said`
  and `:check_rule` attributes to keep what the check made of words that went out.

  Options:

    * `:attribute` - the attribute holding the words
    * `:place` - where they're written, as in `Huddlz.RulesCheck.check/3`
    * `:source` - `{:huddl | :group, attribute}`, the page staff are pointed to
      when words are held

  Words that don't go out are kept nowhere, except those held for staff. Held words
  don't go out later either, until staff have looked at them.

  The check runs before the transaction, because reading takes seconds and nothing
  should wait on a database connection meanwhile. What it depends on about the
  writer is asked again inside the transaction. Anything else that can change in
  those seconds, like the writer still being an organizer, is for the action to ask
  again.

  The same words by the same person are read one submission at a time; see
  `Huddlz.Accounts.WordsBeingRead`.

  List this after the changes that lock anything else. Its hook then goes in front of
  theirs, and accounts are locked before groups everywhere.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.{Forbidden, Invalid}
  alias Huddlz.Accounts
  alias Huddlz.Accounts.{AccountLifecycleLock, AccountReport, User}
  alias Huddlz.RateLimit
  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.NotSent
  alias Huddlz.Vault

  @an_hour :timer.hours(1)
  @readings_an_hour 30

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    changeset
    |> Changeset.around_transaction(&one_at_a_time(&1, &2, opts, actor))
    |> Changeset.before_transaction(&check(&1, opts, actor))
    |> Changeset.before_action(&check_again(&1, opts, actor), prepend?: true)
  end

  defp one_at_a_time(changeset, submit, _opts, nil), do: submit.(changeset)

  defp one_at_a_time(changeset, submit, opts, %{id: id}) do
    fingerprint = changeset |> Changeset.get_attribute(opts[:attribute]) |> Vault.fingerprint()

    case Accounts.start_reading(id, fingerprint, authorize?: false) do
      {:ok, reading} ->
        try do
          submit.(changeset)
        after
          Accounts.finish_reading(reading, authorize?: false)
        end

      # There's a mark for them already. A deleted account can't make one either.
      {:error, %Invalid{errors: [%InvalidAttribute{}]}} ->
        {:error, NotSent.exception(reason: :being_checked)}

      {:error, error} ->
        {:error, error}
    end
  end

  defp check(%{valid?: false} = changeset, _opts, _actor), do: changeset

  defp check(changeset, opts, actor) do
    words = Changeset.get_attribute(changeset, opts[:attribute])

    with {:ok, writer} <- current(actor),
         :ok <- may_write(writer),
         :ok <- not_held(writer, words),
         :ok <- available(),
         :ok <- within_limit(writer) do
      words
      |> RulesCheck.check(opts[:place], still_allowed?: fn -> still_allowed(writer) == :ok end)
      |> decide(changeset, opts, writer)
    else
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  defp check_again(changeset, opts, actor) do
    writer = lock(actor)

    with :ok <- may_write(writer),
         :ok <- not_held(writer, Changeset.get_attribute(changeset, opts[:attribute])) do
      changeset
    else
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  # Suspending or deleting the account, taking the agreement back and holding the
  # same words either finish before this, and are seen, or wait for it.
  defp lock(%{id: id}) do
    AccountLifecycleLock.take(id, :shared)
    Ash.get!(User, id, lock: "FOR NO KEY UPDATE", authorize?: false)
  end

  # Asked of the database: someone can take their agreement back in one tab and
  # write in another.
  defp current(%User{id: id}), do: Accounts.get_user(id, authorize?: false)
  defp current(nil), do: {:error, NotSent.exception(reason: :not_agreed)}

  defp still_allowed(writer) do
    with {:ok, writer} <- current(writer), do: may_write(writer)
  end

  defp may_write(writer) do
    cond do
      User.suspended?(writer) or User.deleted?(writer) -> {:error, Forbidden.exception([])}
      User.agreed_to_rules_check?(writer) -> :ok
      true -> {:error, NotSent.exception(reason: :not_agreed)}
    end
  end

  defp not_held(%{id: id}, words) do
    case Accounts.words_still_held!(id, words, authorize?: false) do
      [] -> :ok
      [report | _] -> {:error, NotSent.exception(reason: :held, rule: report.held_as)}
    end
  end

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

  # Nothing more is read once the agreement is taken back or the account is closed,
  # which can be why there's no answer.
  defp decide(%{verdict: :later}, changeset, _opts, writer) do
    case still_allowed(writer) do
      :ok -> Changeset.add_error(changeset, NotSent.exception(reason: :unavailable))
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end

  defp decide(%{verdict: :alert} = found, changeset, opts, writer) do
    hold(changeset, found, opts, writer)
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

  # They were read while the agreement stood, so they're held whatever has become of
  # it, or of the account, since. Holding the same words twice would only give staff
  # the same thing to look at again.
  defp hold(changeset, found, opts, writer) do
    {type, id} = opts[:source]
    words = Changeset.get_attribute(changeset, opts[:attribute])

    held = %{
      reported_user_id: writer.id,
      held_words: words,
      held_as: found.rule,
      source_type: type,
      source_id: Changeset.get_attribute(changeset, id)
    }

    {:ok, _} =
      Ash.transact(AccountReport, fn ->
        if not_held(lock(writer), words) == :ok,
          do: Accounts.hold_words!(held, authorize?: false)
      end)
  end
end
