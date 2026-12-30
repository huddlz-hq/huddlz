defmodule Huddlz.Accounts.Mailbox do
  @moduledoc """
  The inbox behind an email address. One inbox answers to many spellings:
  capitals never matter, most providers ignore a `+tag`, and Gmail also
  ignores dots and answers at googlemail.com.

  Two accounts may share an inbox. Only a suspension looks past the
  spelling, so the person cannot return through the inbox they were
  suspended with; see `barred?/1` and
  `Huddlz.Accounts.User.Changes.RefuseBarredInbox`.
  """

  alias Huddlz.Accounts.User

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

  @doc """
  True when an address reaches the inbox of a suspended account. An address the
  account never confirmed may be someone else's, so it bars nobody.
  """
  @spec barred?(String.t() | Ash.CiString.t()) :: boolean()
  def barred?(email) do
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
