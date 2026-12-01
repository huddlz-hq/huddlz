defmodule Huddlz.Accounts.Checks.ConfirmedActor do
  @moduledoc """
  Requires current proof of address ownership, even for an actor loaded
  before the account became unconfirmed. Tokens identify an account;
  they do not freeze its eligibility to participate.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Accounts.User

  @impl true
  def describe(_opts), do: "confirm your email before participating"

  @doc "Whether the browser can currently verify the account's confirmation."
  def confirmed?(actor), do: match?(actor, %{}, []) == true

  @impl true
  def match?(%{id: id}, _context, _opts) do
    case Ash.get(User, id, authorize?: false, not_found_error?: false) do
      {:ok, %User{confirmed_at: %DateTime{}}} -> true
      {:ok, _unconfirmed_or_missing} -> false
      {:error, error} -> {:error, error}
    end
  end

  def match?(_actor, _context, _opts), do: false
end
