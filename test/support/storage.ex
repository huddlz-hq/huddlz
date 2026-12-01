defmodule Huddlz.Test.Storage do
  @moduledoc """
  Chromium serves real uploads throughout the browser context's lifetime.
  The ordinary suite uses Mox to observe writes and exercise storage errors.
  Both runners share the same compiled test build.
  """
  @behaviour Huddlz.Storage

  @impl true
  def put(source, path, type), do: adapter().put(source, path, type)

  @impl true
  def copy(source, path, type), do: adapter().copy(source, path, type)

  @impl true
  def delete(path), do: adapter().delete(path)

  @impl true
  def read(path), do: adapter().read(path)

  @impl true
  def url(path), do: adapter().url(path)

  @impl true
  def exists?(path), do: adapter().exists?(path)

  defp adapter do
    if System.get_env("HUDDLZ_BROWSER_TEST") == "1",
      do: Huddlz.Storage.Local,
      else: Huddlz.MockStorage
  end
end
