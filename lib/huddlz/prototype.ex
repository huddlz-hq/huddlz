defmodule Huddlz.Prototype do
  @moduledoc """
  PROTOTYPE, throwaway. Messages on a huddl, read by the rules check first.

  Lives on its own branch to answer one question: does this feel right to use?
  Start it with `scripts/messaging_prototype.sh`. Messages stay in memory and
  are gone when the server stops. Everything here is off unless that script
  turned it on.
  """

  def on?, do: System.get_env("MESSAGING_PROTOTYPE") == "1"
end
