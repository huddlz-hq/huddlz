defmodule Huddlz.Geocoding do
  @moduledoc """
  Geocoding behaviour and facade for converting addresses to coordinates.
  Delegates to the configured adapter (Google Maps in production, Mox in test).
  """

  @type coordinates :: %{latitude: float(), longitude: float()}

  @doc "Geocode an address string to latitude/longitude coordinates"
  @callback geocode(String.t()) :: {:ok, coordinates()} | {:error, term()}

  @adapter Application.compile_env(:huddlz, [:geocoding, :adapter], Huddlz.Geocoding.Google)

  @doc """
  Geocode an address to coordinates using the configured adapter.
  """
  def geocode(address), do: @adapter.geocode(address)

  @doc """
  Returns a user-facing error message for geocoding failures.
  """
  @spec error_message(atom()) :: String.t()
  def error_message(:not_found), do: "Could not find that location. Try a more specific address."
  def error_message(_), do: "Location search is currently unavailable."
end
