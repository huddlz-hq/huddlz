defmodule Huddlz.Accounts.Checks.ImpersonatedActor do
  @moduledoc """
  True while an administrator is viewing huddlz as the actor. The browser
  session attaches the impersonation to the actor, so only requests made
  from that session match. Use it to refuse what would outlive the session.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Admin.Impersonation

  @impl true
  def describe(_opts), do: "an administrator is viewing huddlz as this person"

  @impl true
  def match?(%{__metadata__: %{impersonation: %Impersonation{}}}, _context, _opts), do: true
  def match?(_actor, _context, _opts), do: false
end
