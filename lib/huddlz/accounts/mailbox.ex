defmodule Huddlz.Accounts.Mailbox do
  @moduledoc """
  The inbox behind an email address. One inbox answers to many spellings:
  capitals never matter, most providers ignore a `+tag`, and Gmail also
  ignores dots and answers at googlemail.com.

  Two accounts may share an inbox. Only a suspension looks past the
  spelling, so the person cannot return through the inbox they were
  suspended with; see `barred?/1` and
  `Huddlz.Accounts.User.Changes.RefuseBarredInbox`.

  Deleting an account clears its address. If a report on it was still open,
  a fingerprint of the inbox stays, which holds the inbox while such a
  report is open or once an administrator has suspended the account. It is
  forgotten when neither can happen again; see `forget_released/0`.
  """

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.Vault

  require Ash.Query

  @gmail ["gmail.com", "googlemail.com"]

  @doc "The inbox an address reaches, spelled one way."
  @spec of(String.t() | Ash.CiString.t()) :: String.t()
  def of(email) do
    {name, domain} = split(email)

    if domain in @gmail,
      do: String.replace(untagged(name), ".", "") <> "@gmail.com",
      else: untagged(name) <> "@" <> domain
  end

  @doc "What a deleted account keeps to hold its inbox."
  @spec fingerprint(String.t() | Ash.CiString.t()) :: String.t()
  def fingerprint(email), do: email |> of() |> Vault.fingerprint()

  @doc """
  True when an address reaches the inbox of a suspended account, or one held
  after its account was deleted. An address the account never confirmed may be
  someone else's, so it bars nobody.
  """
  @spec barred?(String.t() | Ash.CiString.t()) :: boolean()
  def barred?(email), do: suspended?(email) or held?(email)

  @doc """
  Holds the inbox of an account that was deleted just before a report on it was
  made. `before` is the account while it still had its address. One the person never
  confirmed may be someone else's, so it isn't held.
  """
  @spec hold(User.t(), User.t()) :: :ok
  def hold(%User{held_inbox: nil} = deleted, %User{confirmed_at: %DateTime{}} = before) do
    Accounts.hold_inbox!(deleted, fingerprint(before.email), authorize?: false)
    :ok
  end

  def hold(_deleted, _before), do: :ok

  @doc """
  Forgets the inboxes no longer held: the account is not suspended, and every
  report on it has expired, so none can be reopened.
  """
  @spec forget_released() :: :ok
  def forget_released do
    User
    |> Ash.Query.filter(
      not is_nil(held_inbox) and is_nil(suspended_at) and
        not exists(reports_received, expires_at > now())
    )
    |> Ash.bulk_update!(:forget_held_inbox, %{}, authorize?: false, strategy: :atomic)

    :ok
  end

  defp held?(email) do
    fingerprint = fingerprint(email)

    User
    |> Ash.Query.filter(
      held_inbox == ^fingerprint and (not is_nil(suspended_at) or open_report_count > 0)
    )
    |> Ash.exists?(authorize?: false)
  end

  defp suspended?(email) do
    mailbox = of(email)
    {_name, domain} = split(email)
    domains = if domain in @gmail, do: @gmail, else: [domain]

    User
    |> Ash.Query.filter(
      not is_nil(suspended_at) and not is_nil(confirmed_at) and
        fragment("lower(split_part(?::text, '@', 2)) = ANY(?)", email, ^domains)
    )
    |> Ash.Query.select([:email])
    |> Ash.read!(authorize?: false)
    |> Enum.any?(&(of(&1.email) == mailbox))
  end

  defp split(email) do
    [name | domain] =
      email |> to_string() |> String.trim() |> String.downcase() |> String.split("@", parts: 2)

    {name, Enum.join(domain)}
  end

  # An address may start with a plus; what follows it is then the whole name.
  defp untagged("+" <> _ = name), do: name
  defp untagged(name), do: name |> String.split("+", parts: 2) |> hd()
end
