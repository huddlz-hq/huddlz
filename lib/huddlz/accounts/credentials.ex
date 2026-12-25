defmodule Huddlz.Accounts.Credentials do
  @moduledoc """
  What signs an account in, ended with the caller's transaction: its stored
  tokens, so existing sessions and bearer tokens die with them, and its API
  keys. A nested write is attributed through `Huddlz.Audit.nested_opts/2`.
  """

  alias Huddlz.Accounts.{ApiKey, Token, User}

  require Ash.Query

  @doc "Revoke the account's stored tokens, or those `query` narrows them to."
  def revoke_tokens(%User{} = user, query \\ Token) do
    %{status: :success} =
      Ash.bulk_update(
        query,
        :revoke_all_stored_for_subject,
        %{subject: AshAuthentication.user_to_subject(user)},
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_errors?: true,
        stop_on_error?: true
      )

    :ok
  end

  @doc "Destroy the account's API keys, so a later restoration cannot revive them."
  def destroy_api_keys(%User{} = user, opts) do
    ApiKey
    |> Ash.Query.filter(user_id == ^user.id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn key ->
      key
      |> Ash.Changeset.for_destroy(:destroy, %{}, opts)
      |> Ash.destroy!(authorize?: false)
    end)
  end
end
