defmodule Huddlz.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use Huddlz.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      alias Huddlz.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Huddlz.DataCase
      import Huddlz.Test.MoxHelpers
      import Huddlz.Generator
    end
  end

  setup tags do
    Huddlz.DataCase.setup_sandbox(tags)

    Mox.stub_with(Huddlz.MockGeocoding, Huddlz.GeocodingStub)
    Mox.stub_with(Huddlz.MockPlaces, Huddlz.PlacesStub)
    Mox.stub_with(Huddlz.MockStorage, Huddlz.Storage.Local)

    :ok
  end

  alias Ecto.Adapters.SQL.Sandbox

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Huddlz.Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
  end

  @doc "Wait for the sitemap refresh lock on the current sandbox transaction."
  def lock_sitemap_refresh do
    # A previous sandbox owner can stop before PostgreSQL finishes its rollback.
    Huddlz.Repo.query!("SELECT pg_advisory_xact_lock(258, 1)", [], timeout: 5_000)
    :ok
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
