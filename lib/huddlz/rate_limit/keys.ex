defmodule Huddlz.RateLimit.Keys do
  @moduledoc """
  Bucket-key functions for the rate limits on actions.

  The auth actions on `Huddlz.Accounts.User` are mostly keyed by the **email** being
  acted on, not the caller's IP. Email is an argument/attribute of each action, so it is
  available no matter how the action is invoked — the JSON API controller,
  AshAuthentication's generated routes, or the sign-in/register LiveViews over the
  websocket. (A request-level plug can only see the first two, which is why limiting
  lives on the action.)

  Per-email keying targets the threats where a single email is the victim: password
  guessing against one account, and registration/reset-email bombing of one address.
  Sign-ups count per network too, against bulk sign-ups from one source. Doing the
  same for password spray is a deliberate follow-up — see `docs/api-followups.md`.
  """

  alias Ash.{ActionInput, Changeset, Query}

  @doc "Key for `:sign_in_with_password` (a read action)."
  def sign_in(%Query{} = query, _context) do
    "auth:sign_in:" <> normalize(Query.get_argument(query, :email))
  end

  @doc "Key for `:register_with_password` (a create action)."
  def register(%Changeset{} = changeset, _context) do
    "auth:register:" <> normalize(Changeset.get_attribute(changeset, :email))
  end

  @doc """
  Key for `:register_with_password`, by the network it came from. Callers put the
  visitor's address in the context as `:remote_ip`; those that don't share one count.
  """
  def network_sign_ups(%Changeset{context: context}, _context),
    do: "auth:network_sign_ups:" <> network(context[:remote_ip])

  @doc "Key for `:request_password_reset_token` (a generic action)."
  def password_reset(%ActionInput{} = input, _context) do
    "auth:password_reset:" <> normalize(ActionInput.get_argument(input, :email))
  end

  @doc "Key for `:delete_account` (an update action, keyed by user id)."
  def delete_account(%Changeset{data: %{id: id}}, _context) do
    "auth:delete_account:" <> to_string(id)
  end

  @doc "Key for the actions that have an AI read someone's words, by who wrote them."
  def rules_check(%Changeset{}, %{actor: actor}), do: "rules_check:#{actor && actor.id}"

  @doc "Key for `:invite` and `:add_member`, which share one count per person doing it."
  def invitations(%Changeset{}, %{actor: actor}), do: "invitations:#{actor && actor.id}"

  # An IPv6 network hands out addresses by the billion, all with the same first half.
  defp network(nil), do: "unknown"
  defp network(address), do: address |> Tuple.to_list() |> Enum.take(4) |> Enum.join(".")

  # Email is a `:ci_string`; fold to a stable lower-case string so casing/whitespace
  # variants of the same address share a bucket. A missing email (the action will
  # reject it anyway) buckets together under the empty suffix.
  defp normalize(nil), do: ""
  defp normalize(email), do: email |> to_string() |> String.trim() |> String.downcase()
end
