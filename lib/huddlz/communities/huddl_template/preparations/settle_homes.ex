defmodule Huddlz.Communities.HuddlTemplate.Preparations.SettleHomes do
  @moduledoc """
  Before a series is read, gives any series written without a group its home
  (see `Huddlz.Communities.HuddlTemplate.Homes`), so no reader meets one.
  """

  use Ash.Resource.Preparation

  alias Huddlz.Communities.HuddlTemplate.Homes

  @impl true
  def prepare(query, _opts, _context) do
    Ash.Query.before_action(query, fn query ->
      :ok = Homes.settle()
      query
    end)
  end
end
