defmodule Huddlz.Communities.GroupInvitation.Changes.ResolveRecipient do
  @moduledoc """
  Binds an invitation to an account only when that account has confirmed its
  address. An address held by an unconfirmed account stays an email
  invitation until the account proves it owns the inbox.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts.User

  @impl true
  def change(changeset, _opts, _context) do
    case recipient(changeset) do
      {:ok, user} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:invitee_id, user && user.id)
        |> Ash.Changeset.force_change_attribute(:email, email(changeset, user))

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp recipient(changeset) do
    case Ash.Changeset.get_argument(changeset, :invitee_id) do
      nil ->
        User
        |> Ash.Query.for_read(:get_by_email, %{
          email: Ash.Changeset.get_argument(changeset, :email)
        })
        |> Ash.read_one(authorize?: false)
        |> confirmed_or_none()

      id ->
        User |> Ash.get(id, authorize?: false) |> confirmed_or_error()
    end
  end

  defp confirmed_or_none({:ok, %User{confirmed_at: nil}}), do: {:ok, nil}
  defp confirmed_or_none(result), do: result

  defp confirmed_or_error({:ok, %User{confirmed_at: nil}}),
    do: {:error, field: :invitee_id, message: "has not confirmed their email address"}

  defp confirmed_or_error(result), do: result

  defp email(changeset, nil), do: Ash.Changeset.get_argument(changeset, :email)
  defp email(_changeset, user), do: user.email
end
