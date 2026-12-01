defmodule Huddlz.Communities.GroupInvitation.Changes.ResolveRecipient do
  @moduledoc "Binds a new invitation only to an account with a confirmed address."
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context), do: Ash.Changeset.before_action(changeset, &resolve/1)

  defp resolve(changeset) do
    accounts = changeset.context.invitation_accounts

    case Ash.Changeset.get_argument(changeset, :invitee_id) do
      nil ->
        email = Ash.Changeset.get_argument(changeset, :email)

        account =
          Enum.find(
            accounts,
            &(Ash.CiString.compare(&1.email, email) == :eq and &1.confirmed_at != nil)
          )

        set_recipient(changeset, account, email)

      id ->
        case Enum.find(accounts, &(&1.id == id)) do
          %{confirmed_at: %DateTime{}} = account ->
            set_recipient(changeset, account, account.email)

          nil ->
            Ash.Changeset.add_error(changeset, field: :invitee_id, message: "was not found")

          _ ->
            Ash.Changeset.add_error(changeset,
              field: :invitee_id,
              message: "has not confirmed their email address"
            )
        end
    end
  end

  defp set_recipient(changeset, account, email) do
    changeset
    |> Ash.Changeset.force_change_attribute(:invitee_id, account && account.id)
    |> Ash.Changeset.force_change_attribute(:email, email)
  end
end
