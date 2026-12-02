defmodule Huddlz.Social.DeliveryTest do
  # Stubs the platforms' webhooks through Req.Test, owned by this process.
  use Huddlz.DataCase, async: true

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.SocialPost

  setup do
    test = self()

    Req.Test.stub(Huddlz.Social, fn conn ->
      send(test, {:social_post, conn.body_params["text"]})
      Req.Test.json(conn, %{"ok" => true})
    end)

    owner = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

    connection =
      generate(social_connection(group_id: group.id, moments: [:morning_of], actor: owner))

    huddl =
      generate(
        huddl(
          group_id: group.id,
          date: Date.add(eastern_today(), 10),
          start_time: ~T[18:00:00],
          duration_minutes: 120,
          actor: owner
        )
      )

    %{owner: owner, connection: connection, huddl: huddl}
  end

  test "an interrupted acknowledgement never hands the same post to the platform again", %{
    huddl: huddl
  } do
    test = self()

    Req.Test.stub(Huddlz.Social, fn _conn ->
      send(test, :platform_received_post)
      raise "delivery acknowledgement interrupted"
    end)

    post = morning_of(huddl)
    Ash.Seed.update!(post, %{due_at: DateTime.add(DateTime.utc_now(), -1, :second)})
    AshOban.schedule(SocialPost, :deliver)
    Oban.drain_queue(queue: :social)
    Oban.drain_queue(queue: :social, with_safety: true)
    assert_received :platform_received_post

    Oban.drain_queue(queue: :social, with_safety: true, with_scheduled: true)
    refute_received :platform_received_post
  end

  for refusal <- [:econnrefused, :nxdomain, 429, 503] do
    test "a webhook refusal (#{inspect(refusal)}) retries while the post is due", %{huddl: huddl} do
      Req.Test.expect(Huddlz.Social, fn conn -> webhook_error(conn, unquote(refusal)) end)
      due_now(huddl)

      assert %{failure: 1} = Oban.drain_queue(queue: :social, with_safety: true)
      assert morning_of(huddl).state == :scheduled
      assert %{success: 1} = Oban.drain_queue(queue: :social, with_scheduled: true)
      assert_received {:social_post, _}
      assert morning_of(huddl).state == :sent
    end
  end

  for unknown <- [:timeout, :closed, 504] do
    test "an unconfirmed webhook handoff (#{inspect(unknown)}) stays in Recent Posts", context do
      %{huddl: huddl, owner: owner} = context
      Req.Test.expect(Huddlz.Social, fn conn -> webhook_error(conn, unquote(unknown)) end)
      post = due_now(huddl)

      Oban.drain_queue(queue: :social, with_safety: true)
      AshOban.Test.schedule_and_run_triggers(SocialPost, drain_queues?: true)
      refute_received {:social_post, _}

      assert [%{id: id, state: :not_sent}] =
               SocialPost
               |> Ash.Query.for_read(:recent_for_group, %{group_id: huddl.group_id})
               |> Ash.read!(actor: owner)

      assert id == post.id
    end
  end

  test "a refused post whose window expires skips its retry", %{huddl: huddl} do
    Req.Test.expect(Huddlz.Social, &Req.Test.transport_error(&1, :econnrefused))
    post = due_now(huddl)
    assert %{failure: 1} = Oban.drain_queue(queue: :social, with_safety: true)
    Ash.Seed.update!(post, %{due_at: DateTime.add(DateTime.utc_now(), -16, :minute)})

    Oban.drain_queue(queue: :social, with_scheduled: true)
    refute_received {:social_post, _}
    assert morning_of(huddl).state == :skipped
  end

  defp due_now(huddl) do
    post = morning_of(huddl)
    Ash.Seed.update!(post, %{due_at: DateTime.add(DateTime.utc_now(), -1, :second)})
    AshOban.schedule(SocialPost, :deliver)
    Oban.drain_queue(queue: :social)
    post
  end

  defp webhook_error(conn, reason) when is_atom(reason),
    do: Req.Test.transport_error(conn, reason)

  defp webhook_error(conn, status), do: Plug.Conn.resp(conn, status, "unavailable")

  test "a post queued before its huddl moved later waits for the new time", %{
    owner: owner,
    huddl: huddl
  } do
    post = morning_of(huddl)
    Ash.Seed.update!(post, %{due_at: DateTime.add(DateTime.utc_now(), -1, :second)})

    # The scheduler queues the post's job, then the huddl moves a day later
    # before the job runs.
    AshOban.schedule(SocialPost, :deliver)
    Oban.drain_queue(queue: :social)

    Communities.update_huddl!(
      huddl,
      %{
        starts_at: DateTime.add(huddl.starts_at, 1, :day),
        ends_at: DateTime.add(huddl.ends_at, 1, :day)
      },
      actor: owner
    )

    Oban.drain_queue(queue: :social)

    refute_received {:social_post, _}
    post = morning_of(huddl)
    assert post.state == :scheduled
    assert DateTime.after?(post.due_at, DateTime.utc_now())
  end

  test "a huddl moved to another time zone gives its old time where it was", %{
    owner: owner,
    connection: connection,
    huddl: huddl
  } do
    Ash.Seed.seed!(SocialPost, %{
      social_connection_id: connection.id,
      huddl_id: huddl.id,
      occasion: :week_before,
      due_at: DateTime.add(DateTime.utc_now(), -1, :day) |> DateTime.truncate(:second),
      state: :sent
    })

    # The address book place is in Chicago; the huddl keeps its 6:00 PM
    # there, an hour later than it was in New York.
    chicago = generate(group_location(group_id: huddl.group_id, actor: owner))

    moved =
      Communities.update_huddl!(huddl, %{group_location_id: chicago.id}, actor: owner)

    assert moved.time_zone == "America/Chicago"
    AshOban.Test.schedule_and_run_triggers(SocialPost, drain_queues?: true)

    assert_received {:social_post, text}

    was =
      huddl.starts_at
      |> DateTime.shift_zone!("America/New_York")
      |> Calendar.strftime("%a, %b %-d at 6:00 PM %Z")

    now =
      moved.starts_at
      |> DateTime.shift_zone!("America/Chicago")
      |> Calendar.strftime("%a, %b %-d at 6:00 PM %Z")

    assert text =~ "is now #{now} (was #{was})."
  end

  test "an existing ordinary announcement is delivered only once", context do
    %{huddl: huddl, connection: connection} = context

    for occasion <- [:series, :when_published] do
      Ash.Seed.seed!(SocialPost, %{
        social_connection_id: connection.id,
        huddl_id: huddl.id,
        occasion: occasion,
        due_at: DateTime.utc_now() |> DateTime.truncate(:second),
        state: :scheduled
      })
    end

    AshOban.Test.schedule_and_run_triggers(SocialPost, drain_queues?: true)
    assert_received {:social_post, _}
    refute_received {:social_post, _}

    assert [%{occasion: :when_published}] =
             SocialPost |> Ash.Query.filter(state == :sent) |> Ash.read!(authorize?: false)
  end

  test "upcoming announcements reflect current membership", context do
    %{huddl: huddl, connection: connection, owner: owner} = context

    queued =
      Ash.Seed.seed!(SocialPost, %{
        social_connection_id: connection.id,
        huddl_id: huddl.id,
        occasion: :series,
        due_at: DateTime.add(DateTime.utc_now(), 1, :hour),
        state: :scheduled
      })

    assert [%{occasion: :when_published}] =
             SocialPost
             |> Ash.Query.for_read(:upcoming_for_group, %{group_id: huddl.group_id})
             |> Ash.Query.filter(id == ^queued.id)
             |> Ash.read!(actor: owner)

    assert Ash.get!(SocialPost, queued.id, authorize?: false).occasion == :series
  end

  defp morning_of(huddl) do
    SocialPost
    |> Ash.Query.filter(huddl_id == ^huddl.id and occasion == :morning_of)
    |> Ash.read_one!(authorize?: false)
  end
end
