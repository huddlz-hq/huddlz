defmodule Huddlz.Communities.HuddlBackgroundJobsTest do
  @moduledoc """
  Every background job on a huddl, run the way production runs it.

  A job loads the huddl with no actor. Until the field policies let jobs read
  the whole record, that load came back with the cancellation reason and the
  turnout hidden, and any job whose action was audited failed on every run
  while tests that called the action directly kept passing. This runs each
  trigger's generated scheduler and worker instead. A trigger added without
  a case here fails the first test.
  """

  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Communities.Huddl
  alias Huddlz.ObanTriggers

  @stamps %{
    send_24h_reminder: :reminder_24h_sent_at,
    send_1h_reminder: :reminder_1h_sent_at,
    suggest_joining: :join_suggestions_sent_at
  }

  setup do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    %{owner: owner, group: group}
  end

  test "every trigger on a huddl has a case below" do
    triggers = Huddl |> AshOban.Info.oban_triggers_and_scheduled_actions() |> Enum.map(& &1.name)

    assert Enum.sort(triggers) == Enum.sort(Map.keys(@stamps))
  end

  for {trigger, stamp} <- @stamps do
    test "#{trigger} runs with no actor and stamps the huddl", context do
      huddl = due_for(unquote(trigger), context)

      assert [{:ok, %Huddl{}}] = ObanTriggers.run!(Huddl, unquote(trigger))
      assert %DateTime{} = Map.fetch!(reload(huddl), unquote(stamp))

      # A worker replay after the stamp committed must also skip the fan-out.
      replay = AshOban.build_trigger(huddl, unquote(trigger)) |> Oban.insert!() |> Repo.reload!()
      worker = AshOban.Info.oban_trigger(Huddl, unquote(trigger)).worker
      assert {:cancel, :trigger_no_longer_applies} = worker.perform(replay)
      Repo.delete!(replay)

      # Once stamped it is no longer due.
      assert [] = ObanTriggers.run!(Huddl, unquote(trigger))
    end
  end

  test "a job reads the fields that are hidden from everyone but organizers", context do
    huddl = due_for(:suggest_joining, context)
    Huddlz.Communities.record_turnout!(huddl, %{in_room: 4}, actor: context.owner)

    assert %Ash.ForbiddenField{} = Ash.get!(Huddl, huddl.id).turnout_in_room

    as_a_job =
      Huddl
      |> Ash.Query.for_read(:due_for_join_suggestions, %{},
        context: %{private: %{ash_oban?: true}}
      )
      |> Ash.read_one!()

    assert as_a_job.turnout_in_room == 4
  end

  test "the scheduler's reads and actions are closed to everyone else", context do
    huddl = due_for(:suggest_joining, context)

    # A read that is refused comes back empty rather than as an error.
    assert {:ok, []} = Huddl |> Ash.Query.for_read(:due_for_join_suggestions) |> Ash.read()

    assert {:ok, []} =
             Huddl
             |> Ash.Query.for_read(:due_for_join_suggestions, %{}, actor: context.owner)
             |> Ash.read()

    assert {:error, %Ash.Error.Forbidden{}} =
             huddl
             |> Ash.Changeset.for_update(:suggest_joining, %{}, actor: context.owner)
             |> Ash.update()
  end

  defp due_for(:send_24h_reminder, context), do: starting_in(context, 3)
  defp due_for(:send_1h_reminder, context), do: starting_in(context, 1 / 2)

  defp due_for(:suggest_joining, %{owner: owner, group: group}) do
    generate(past_huddl(group_id: group.id, creator_id: owner.id, is_private: false))
  end

  defp starting_in(%{owner: owner, group: group}, hours) do
    starts_at = DateTime.add(DateTime.utc_now(), round(hours * 3600), :second)

    huddl(group_id: group.id, creator_id: owner.id)
    |> generate()
    |> Ash.Seed.update!(%{starts_at: starts_at, ends_at: DateTime.add(starts_at, 1, :hour)})
  end

  defp reload(huddl), do: Ash.get!(Huddl, huddl.id, authorize?: false)
end
