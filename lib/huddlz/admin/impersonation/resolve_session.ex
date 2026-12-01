defmodule Huddlz.Admin.Impersonation.ResolveSession do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  alias Huddlz.Accounts.User
  alias Huddlz.Admin.Impersonation

  @impl true
  def run(input, _opts, %{actor: %User{id: user_id}}) do
    # This trusted lookup is constrained to the authenticated session's target.
    # The initiating administrator is needed to restore/stop that session.
    case Ash.get(Impersonation, input.arguments.id,
           load: [:admin, :user, :credentials_active],
           authorize?: false
         ) do
      {:ok, %Impersonation{user_id: ^user_id, ended_at: nil} = record} ->
        if User.admin?(record.admin) and not User.suspended?(record.admin) and
             not User.admin?(record.user) and not User.suspended?(record.user) and
             (is_nil(record.viewing_jti) or record.credentials_active) do
          {:ok, record}
        else
          Impersonation.close_if_open!(record.id)
          {:ok, nil}
        end

      _ ->
        {:ok, nil}
    end
  end

  def run(_input, _opts, _context), do: {:ok, nil}
end
