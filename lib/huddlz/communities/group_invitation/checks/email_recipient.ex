defmodule Huddlz.Communities.GroupInvitation.Checks.EmailRecipient do
  @moduledoc false
  use Ash.Policy.SimpleCheck

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.GroupInvitation.EmailToken

  @impl true
  def describe(_opts), do: "actor owns the invitation email and its signed link"

  @impl true
  def match?(%{id: _} = actor, %{subject: changeset}, _opts) do
    token = Ash.Changeset.get_argument(changeset, :token)

    EmailToken.verify(token) == {:ok, changeset.data.id} and
      is_nil(changeset.data.invitee_id) and owns_address?(actor, changeset.data.email)
  end

  def match?(_actor, _context, _opts), do: false

  def owns_address?(%{id: id}, email) do
    case Ash.get(User, id, authorize?: false) do
      {:ok, user} -> Ash.CiString.compare(user.email, email) == :eq
      _ -> false
    end
  end

  def owns_address?(_actor, _email), do: false
end
