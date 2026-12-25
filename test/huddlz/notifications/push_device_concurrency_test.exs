defmodule Huddlz.Notifications.PushDeviceConcurrencyTest do
  @moduledoc """
  Two of a person's phones can register at the same moment, and so can a phone
  and the new password that signs it out. Each decision is made on the account
  as it stands once the other has finished.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [with_session: 1]

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Notifications
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Repo

  test "phones registering together still leave ten" do
    Sandbox.unboxed_run(Repo, fn ->
      user = person()
      for n <- 1..9, do: {:ok, _} = register(user, "#{n}a")

      first = held_open(fn -> register(user, "aa") end)
      assert_receive :done, 5_000
      second = on_its_own_connection(fn -> register(user, "bb") end)

      # Long enough for the second to have finished, were it not waiting.
      refute Task.yield(second, 500)
      send(first.pid, :commit)
      assert {:ok, {:ok, _}} = Task.await(first, 10_000)
      assert {:ok, _} = Task.await(second, 10_000)

      kept = phones(user)
      assert length(kept) == 10
      assert "aa" in kept and "bb" in kept
    end)
  end

  test "a phone registering while the password changes does not outlast the change" do
    Sandbox.unboxed_run(Repo, fn ->
      user = person()

      change = held_open(fn -> change_password(user) end)
      assert_receive :done, 5_000
      registration = on_its_own_connection(fn -> register(user, "aa") end)

      refute Task.yield(registration, 500)
      send(change.pid, :commit)
      assert {:ok, _} = Task.await(change, 10_000)
      assert {:error, _} = Task.await(registration, 10_000)
      assert phones(user) == []
    end)
  end

  defp register(user, token),
    do: Notifications.register_push_device(%{platform: :ios, token: token}, actor: user)

  defp change_password(user) do
    user
    |> Ash.Changeset.for_update(
      :change_password,
      %{
        current_password: "Password123!",
        password: "NewPassword456!",
        password_confirmation: "NewPassword456!"
      },
      actor: user
    )
    |> Ash.update!()
  end

  defp phones(user) do
    PushDevice
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(&1.user_id == user.id))
    |> Enum.map(& &1.token)
  end

  defp person do
    user = with_session(generate(user_with_password()))
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> forget(user) end) end)
    user
  end

  defp forget(user) do
    for resource <- Huddlz.Audit.version_resources() do
      Repo.delete_all(from version in resource, where: version.actor_id == ^user.id)
    end

    Repo.query!(
      "DELETE FROM oban_jobs WHERE args->>'user_id' = $1 OR args->'user_ids' ? $1",
      [user.id]
    )

    Repo.query!("DELETE FROM tokens WHERE subject = $1", [AshAuthentication.user_to_subject(user)])

    Repo.query!("DELETE FROM users WHERE id = $1", [Ecto.UUID.dump!(user.id)])
  end

  defp on_its_own_connection(fun), do: Task.async(fn -> Sandbox.unboxed_run(Repo, fun) end)

  # Runs `fun` in a transaction that stays open until told to commit.
  defp held_open(fun) do
    parent = self()

    on_its_own_connection(fn ->
      Ash.transact(PushDevice, fn ->
        result = fun.()
        send(parent, :done)

        receive do
          :commit -> result
        after
          5_000 -> flunk("Commit signal was not received")
        end
      end)
    end)
  end
end
