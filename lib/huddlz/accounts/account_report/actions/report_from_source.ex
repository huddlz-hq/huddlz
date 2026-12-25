defmodule Huddlz.Accounts.AccountReport.Actions.ReportFromSource do
  @moduledoc """
  Reports an account by naming a group or huddl the actor can see.
  The ordinary account report action checks permission and records the
  source. The caller receives only an acknowledgment on success.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Query.NotFound
  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountBehind
  alias Huddlz.Communities.{Group, Huddl}

  @impl true
  def run(%{arguments: %{group_id: id} = args}, _opts, %{actor: actor}),
    do: report(Group, :group, id, args, actor)

  def run(%{arguments: %{huddl_id: id} = args}, _opts, %{actor: actor}),
    do: report(Huddl, :huddl, id, args, actor)

  defp report(resource, source_type, source_id, args, actor) do
    with {:ok, account_id} <- AccountBehind.fetch(resource, source_id, actor),
         {:ok, _report} <-
           Accounts.report_account(
             %{
               reported_user_id: account_id,
               source_type: source_type,
               source_id: source_id,
               reason: args[:reason],
               details: args[:details]
             },
             actor: actor
           ) do
      :ok
    else
      :error -> {:error, NotFound.exception(resource: resource)}
      {:error, error} -> {:error, error}
    end
  end
end
