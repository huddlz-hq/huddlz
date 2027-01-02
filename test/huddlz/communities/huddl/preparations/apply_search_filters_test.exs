defmodule Huddlz.Communities.Huddl.Preparations.ApplySearchFiltersTest do
  use Huddlz.DataCase, async: true

  import Mox
  import Huddlz.Generator

  setup :verify_on_exit!

  setup do
    # Stub geocoding to return nil (no coordinates) by default
    stub(Huddlz.MockGeocoding, :geocode, fn _address -> {:error, :not_found} end)

    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    # Create huddlz at known locations using seed_generator
    austin_huddl =
      generate(
        huddl_at_location(
          title: "Austin Meetup",
          latitude: 30.2672,
          longitude: -97.7431,
          group_id: group.id,
          creator_id: owner.id
        )
      )

    houston_huddl =
      generate(
        huddl_at_location(
          title: "Houston Meetup",
          latitude: 29.7604,
          longitude: -95.3698,
          group_id: group.id,
          creator_id: owner.id
        )
      )

    dallas_huddl =
      generate(
        huddl_at_location(
          title: "Dallas Meetup",
          latitude: 32.7767,
          longitude: -96.7970,
          group_id: group.id,
          creator_id: owner.id
        )
      )

    no_location_huddl =
      generate(
        huddl_at_location(
          title: "No Location Meetup",
          latitude: nil,
          longitude: nil,
          group_id: group.id,
          creator_id: owner.id
        )
      )

    %{
      owner: owner,
      group: group,
      austin_huddl: austin_huddl,
      houston_huddl: houston_huddl,
      dallas_huddl: dallas_huddl,
      no_location_huddl: no_location_huddl
    }
  end

  describe "location filter" do
    test "filters huddlz within distance radius", %{austin_huddl: austin, owner: owner} do
      # Search near Austin with 50 mile radius
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :upcoming,
          nil,
          30.2672,
          -97.7431,
          50,
          nil,
          actor: owner,
          page: [limit: 20, offset: 0, count: true]
        )

      ids = Enum.map(results, & &1.id)
      assert austin.id in ids
    end

    test "excludes huddlz outside distance radius", %{
      houston_huddl: houston,
      owner: owner
    } do
      # Search near Austin with 10 mile radius - Houston (~162 mi) should be excluded
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :upcoming,
          nil,
          30.2672,
          -97.7431,
          10,
          nil,
          actor: owner,
          page: [limit: 20, offset: 0, count: true]
        )

      ids = Enum.map(results, & &1.id)
      refute houston.id in ids
    end

    test "excludes huddlz with no coordinates from location search", %{
      no_location_huddl: no_loc,
      owner: owner
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :upcoming,
          nil,
          30.2672,
          -97.7431,
          100,
          nil,
          actor: owner,
          page: [limit: 20, offset: 0, count: true]
        )

      ids = Enum.map(results, & &1.id)
      refute no_loc.id in ids
    end

    test "returns all huddlz when no location filter is applied", %{
      austin_huddl: austin,
      houston_huddl: houston,
      dallas_huddl: dallas,
      no_location_huddl: no_loc,
      owner: owner
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :upcoming,
          nil,
          nil,
          nil,
          nil,
          nil,
          actor: owner,
          page: [limit: 20, offset: 0, count: true]
        )

      ids = Enum.map(results, & &1.id)
      assert austin.id in ids
      assert houston.id in ids
      assert dallas.id in ids
      assert no_loc.id in ids
    end

    test "wider radius includes more huddlz", %{owner: owner} do
      {:ok, %{results: near_results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :upcoming,
          nil,
          30.2672,
          -97.7431,
          10,
          nil,
          actor: owner,
          page: [limit: 20, offset: 0, count: true]
        )

      {:ok, %{results: far_results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :upcoming,
          nil,
          30.2672,
          -97.7431,
          100,
          nil,
          actor: owner,
          page: [limit: 20, offset: 0, count: true]
        )

      assert length(far_results) >= length(near_results)
    end
  end

  describe "virtual huddlz near a place" do
    setup %{owner: owner, group: group} do
      far_away = [
        latitude: 40.7128,
        longitude: -74.006,
        creator_id: owner.id
      ]

      private_group = generate(group(owner_id: owner.id, is_public: false, actor: owner))

      %{
        virtual:
          generate(huddl_at_location([group_id: group.id, event_type: :virtual] ++ far_away)),
        unplaced:
          generate(
            huddl_at_location(group_id: group.id, creator_id: owner.id, event_type: :virtual)
          ),
        hybrid:
          generate(huddl_at_location([group_id: group.id, event_type: :hybrid] ++ far_away)),
        private:
          generate(
            huddl_at_location(
              [group_id: private_group.id, event_type: :virtual, is_private: true] ++ far_away
            )
          )
      }
    end

    test "are found however far away their group is", context do
      found = ids_near_austin(generate(user(role: :user)))

      assert context.virtual.id in found
      assert context.unplaced.id in found
    end

    test "do not widen the search to hybrid huddlz", context do
      refute context.hybrid.id in ids_near_austin(context.owner)
    end

    test "stay hidden when their group is private", context do
      assert context.private.id in ids_near_austin(context.owner)
      refute context.private.id in ids_near_austin(generate(user(role: :user)))
      refute context.private.id in ids_near_austin(nil)
    end

    defp ids_near_austin(actor) do
      Huddlz.Communities.search_huddlz!(nil, :upcoming, nil, 30.2672, -97.7431, 25, nil,
        actor: actor,
        page: [limit: 50]
      ).results
      |> Enum.map(& &1.id)
    end
  end

  describe "distance from the place searched" do
    test "orders huddlz across pages", %{owner: owner} = context do
      # Austin to Waco, Houston and Dallas, in that order.
      waco =
        generate(
          huddl_at_location(
            group_id: context.group.id,
            creator_id: owner.id,
            latitude: 31.5493,
            longitude: -97.1467
          )
        )

      first = nearest_to_austin(owner, limit: 2)
      last = List.last(first.results).__metadata__.keyset
      second = nearest_to_austin(owner, limit: 2, after: last)

      assert Enum.map(first.results ++ second.results, & &1.id) == [
               context.austin_huddl.id,
               waco.id
             ]
    end

    test "is unknown when no place is searched", %{owner: owner} do
      huddlz =
        Huddlz.Communities.search_huddlz!(nil, :upcoming, nil, nil, nil, nil, nil,
          actor: owner,
          load: [:distance_miles],
          page: [limit: 50]
        ).results

      assert huddlz != []
      assert Enum.all?(huddlz, &is_nil(&1.distance_miles))
    end

    defp nearest_to_austin(actor, page) do
      Huddlz.Communities.search_huddlz!(nil, :upcoming, nil, 30.2672, -97.7431, 100, nil,
        actor: actor,
        query: [sort: [distance_miles: :asc_nils_last]],
        page: page
      )
    end
  end

  describe "relationship filter" do
    setup %{group: host_group, owner: owner} do
      attendee = generate(user(role: :user))
      stranger = generate(user(role: :user))
      stranger_group = generate(group(owner_id: stranger.id, is_public: true, actor: stranger))

      hosted_by_owner =
        generate(
          huddl_at_location(
            title: "Owner hosts",
            latitude: nil,
            longitude: nil,
            group_id: host_group.id,
            creator_id: owner.id
          )
        )

      hosted_by_stranger =
        generate(
          huddl_at_location(
            title: "Stranger hosts",
            latitude: nil,
            longitude: nil,
            group_id: stranger_group.id,
            creator_id: stranger.id
          )
        )

      hosted_by_stranger
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      %{
        attendee: attendee,
        stranger: stranger,
        hosted_by_owner: hosted_by_owner,
        hosted_by_stranger: hosted_by_stranger
      }
    end

    test ":hosting returns only huddlz the actor created", %{
      owner: owner,
      hosted_by_owner: hosted
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.Huddl
        |> Ash.Query.for_read(:search, %{relationship: :hosting, date_filter: :all}, actor: owner)
        |> Ash.read(actor: owner, page: [limit: 50, count: true])

      ids = Enum.map(results, & &1.id)
      assert hosted.id in ids
      assert Enum.all?(results, &(&1.creator_id == owner.id))
    end

    test ":attending returns huddlz the actor RSVPed but did not create", %{
      attendee: attendee,
      hosted_by_stranger: hosted
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.Huddl
        |> Ash.Query.for_read(:search, %{relationship: :attending, date_filter: :all},
          actor: attendee
        )
        |> Ash.read(actor: attendee, page: [limit: 50, count: true])

      ids = Enum.map(results, & &1.id)
      assert hosted.id in ids
    end

    test ":attending includes huddlz the actor created when they RSVPed", %{
      owner: owner,
      hosted_by_owner: hosted
    } do
      hosted
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: owner)
      |> Ash.update!()

      {:ok, %{results: results}} =
        Huddlz.Communities.Huddl
        |> Ash.Query.for_read(:search, %{relationship: :attending, date_filter: :all},
          actor: owner
        )
        |> Ash.read(actor: owner, page: [limit: 50, count: true])

      assert hosted.id in Enum.map(results, & &1.id)
    end

    test ":member returns huddlz from groups the actor owns or has joined", %{
      group: host_group,
      owner: owner,
      attendee: attendee,
      hosted_by_owner: in_my_group,
      hosted_by_stranger: elsewhere
    } do
      generate(group_member(group_id: host_group.id, user_id: attendee.id, actor: owner))

      for actor <- [attendee, owner] do
        {:ok, %{results: results}} =
          Huddlz.Communities.Huddl
          |> Ash.Query.for_read(:search, %{relationship: :member, date_filter: :all},
            actor: actor
          )
          |> Ash.read(actor: actor, page: [limit: 50, count: true])

        ids = Enum.map(results, & &1.id)
        assert in_my_group.id in ids
        refute elsewhere.id in ids
      end
    end

    test "anonymous actor with :member returns []", %{} do
      {:ok, %{results: results}} =
        Huddlz.Communities.Huddl
        |> Ash.Query.for_read(:search, %{relationship: :member, date_filter: :all}, actor: nil)
        |> Ash.read(actor: nil, page: [limit: 50, count: true])

      assert results == []
    end

    test "anonymous actor with relationship filter returns []", %{} do
      {:ok, %{results: results}} =
        Huddlz.Communities.Huddl
        |> Ash.Query.for_read(:search, %{relationship: :hosting, date_filter: :all}, actor: nil)
        |> Ash.read(actor: nil, page: [limit: 50, count: true])

      assert results == []
    end

    test "no relationship filter returns the broader public set", %{
      hosted_by_owner: a,
      hosted_by_stranger: b,
      attendee: attendee
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.Huddl
        |> Ash.Query.for_read(:search, %{date_filter: :all}, actor: attendee)
        |> Ash.read(actor: attendee, page: [limit: 50, count: true])

      ids = Enum.map(results, & &1.id)
      assert a.id in ids
      assert b.id in ids
    end
  end

  # Santiago's clocks went from 23:59 to 01:00 at the start of September 6, 2026,
  # so that day has no midnight. Havana's went back from 00:59 to 00:00 on
  # November 2, 2025, so that day has two.
  describe "a day whose clocks change at midnight" do
    for {zone, now, last_of_today, first_of_tomorrow} <- [
          {"America/Santiago", ~U[2026-09-05 15:00:00Z], ~U[2026-09-06 03:59:00Z],
           ~U[2026-09-06 04:00:00Z]},
          {"America/Havana", ~U[2025-11-01 15:00:00Z], ~U[2025-11-02 03:59:00Z],
           ~U[2025-11-02 04:00:00Z]}
        ] do
      test "starts at its first moment in #{zone}", %{group: group} do
        [tonight, tomorrow] =
          for starts_at <- [
                unquote(Macro.escape(last_of_today)),
                unquote(Macro.escape(first_of_tomorrow))
              ] do
            ends_at = DateTime.add(starts_at, 1, :minute)

            generate(
              huddl_at_location(group_id: group.id, starts_at: starts_at, ends_at: ends_at)
            ).id
          end

        found = fn date_filter, now ->
          Huddlz.Communities.Huddl
          |> Ash.Query.new()
          |> Ash.Query.set_argument(:now, now)
          |> Ash.Query.for_read(:search, %{
            date_filter: date_filter,
            search_time_zone: unquote(zone)
          })
          |> Ash.read!(actor: nil)
          |> Enum.map(& &1.id)
          |> Enum.filter(&(&1 in [tonight, tomorrow]))
        end

        saturday = unquote(Macro.escape(now))
        assert found.(:today, saturday) == [tonight]
        assert found.(:tomorrow, saturday) == [tomorrow]
        assert found.(:this_weekend, saturday) == [tonight, tomorrow]
        assert found.(:this_week, saturday) == [tonight]

        sunday = unquote(Macro.escape(first_of_tomorrow))
        assert found.(:today, sunday) == [tomorrow]
        assert found.(:this_week, sunday) == [tomorrow]
      end
    end
  end

  describe "query sorting" do
    setup %{owner: owner, group: group} do
      # Three huddlz with distinct (starts_at, inserted_at) orderings so
      # start time and creation time sorting must produce different sequences.
      now = DateTime.utc_now()

      first_inserted =
        generate(
          huddl_at_location(
            title: "First inserted, latest start",
            starts_at: DateTime.add(now, 30 * 24 * 60 * 60, :second),
            ends_at: DateTime.add(now, 30 * 24 * 60 * 60 + 3600, :second),
            latitude: nil,
            longitude: nil,
            group_id: group.id,
            creator_id: owner.id
          )
        )

      middle_inserted =
        generate(
          huddl_at_location(
            title: "Middle inserted, earliest start",
            starts_at: DateTime.add(now, 1 * 24 * 60 * 60, :second),
            ends_at: DateTime.add(now, 1 * 24 * 60 * 60 + 3600, :second),
            latitude: nil,
            longitude: nil,
            group_id: group.id,
            creator_id: owner.id
          )
        )

      last_inserted =
        generate(
          huddl_at_location(
            title: "Last inserted, middle start",
            starts_at: DateTime.add(now, 14 * 24 * 60 * 60, :second),
            ends_at: DateTime.add(now, 14 * 24 * 60 * 60 + 3600, :second),
            latitude: nil,
            longitude: nil,
            group_id: group.id,
            creator_id: owner.id
          )
        )

      %{
        first_inserted: first_inserted,
        middle_inserted: middle_inserted,
        last_inserted: last_inserted
      }
    end

    test "defaults to starts_at ascending", %{
      owner: owner,
      first_inserted: latest_start,
      middle_inserted: earliest_start
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :all,
          nil,
          nil,
          nil,
          nil,
          nil,
          actor: owner,
          page: [limit: 50, count: true]
        )

      ids = Enum.map(results, & &1.id)

      assert Enum.find_index(ids, &(&1 == earliest_start.id)) <
               Enum.find_index(ids, &(&1 == latest_start.id))
    end

    test "explicit inserted_at descending overrides the default", %{
      owner: owner,
      first_inserted: oldest_insert,
      last_inserted: newest_insert
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :all,
          nil,
          nil,
          nil,
          nil,
          nil,
          query: [sort: [inserted_at: :desc]],
          actor: owner,
          page: [limit: 50, count: true]
        )

      ids = Enum.map(results, & &1.id)

      assert Enum.find_index(ids, &(&1 == newest_insert.id)) <
               Enum.find_index(ids, &(&1 == oldest_insert.id))
    end

    test "explicit starts_at ascending sorts chronologically", %{
      owner: owner,
      first_inserted: latest_start,
      middle_inserted: earliest_start,
      last_inserted: middle_start
    } do
      {:ok, %{results: results}} =
        Huddlz.Communities.search_huddlz(
          nil,
          :all,
          nil,
          nil,
          nil,
          nil,
          nil,
          actor: owner,
          query: [sort: [starts_at: :asc]],
          page: [limit: 50, count: true]
        )

      ids = Enum.map(results, & &1.id)
      ordered_ids = [earliest_start.id, middle_start.id, latest_start.id]

      ordered_indexes = Enum.map(ordered_ids, fn id -> Enum.find_index(ids, &(&1 == id)) end)
      assert ordered_indexes == Enum.sort(ordered_indexes)
    end
  end
end
