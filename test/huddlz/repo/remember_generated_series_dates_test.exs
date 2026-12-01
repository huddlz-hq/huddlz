defmodule Huddlz.Repo.RememberGeneratedSeriesDatesTest do
  use Huddlz.DataCase, async: false

  alias Ecto.Migration.Runner
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries

  @version 20_261_201_213_500
  [{migration, _}] =
    Code.require_file("priv/repo/migrations/#{@version}_remember_generated_series_dates.exs")

  @migration migration

  test "existing dates that now share a start keep both huddlz and their guests on retry" do
    owner = generate(user())
    group = generate(group(owner_id: owner.id, actor: owner))

    first =
      generate(
        huddl(
          actor: owner,
          creator_id: owner.id,
          group_id: group.id,
          date: Date.add(eastern_today(), 1),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(eastern_today(), 15)
        )
      )

    job = %Oban.Job{args: %{"huddl_id" => first.id}, attempt: 1, max_attempts: 3}
    assert :ok = RegenerateRecurringSeries.perform(job)

    [earlier, later] =
      Enum.sort_by(RecurrenceHelper.future_instances(first), & &1.starts_at, DateTime)

    migrate(:down)

    # Before the migration an organizer moved one occupied date onto another.
    guests =
      for date <- [earlier, later] do
        guest = generate(user())
        Communities.rsvp_huddl!(date, actor: guest)
        [spot] = Communities.check_user_rsvp!(date.id, actor: guest)
        {date, guest, spot.id}
      end

    Communities.update_huddl!(earlier, %{starts_at: later.starts_at, ends_at: later.ends_at},
      actor: owner
    )

    migrate(:up)
    assert :ok = RegenerateRecurringSeries.perform(job)

    assert Map.new(RecurrenceHelper.future_instances(first), &{&1.id, &1.starts_at}) ==
             %{earlier.id => later.starts_at, later.id => later.starts_at}

    for {date, guest, id} <- guests do
      assert [%{id: ^id}] = Communities.check_user_rsvp!(date.id, actor: guest)
    end
  end

  defp migrate(direction) do
    Runner.run(Repo, Repo.config(), @version, @migration, :forward, direction, direction,
      log: false
    )
  end
end
