defmodule Huddlz.Communities.HuddlTemplateGroupTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Generator

  require Ash.Query

  defp build_series(opts) do
    is_public = Keyword.get(opts, :is_public, false)
    time_zone = Keyword.get(opts, :time_zone, "America/Los_Angeles")
    owner = Generator.generate(Generator.user())

    group =
      Generator.generate(
        Generator.group(
          owner_id: owner.id,
          is_public: is_public,
          time_zone: time_zone,
          actor: owner
        )
      )

    today = Generator.eastern_today()

    first =
      Generator.generate(
        Generator.huddl(
          title: "Victim weekly",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/victim",
          is_private: not is_public,
          date: Date.add(today, 7),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(today, 21)
        )
      )

    Oban.drain_queue(queue: :default)
    template = Ash.get!(HuddlTemplate, first.huddl_template_id, authorize?: false)

    %{owner: owner, group: group, first: first, template: template}
  end

  defp build_stray(template, opts \\ []) do
    time_zone = Keyword.get(opts, :time_zone, "America/New_York")
    event_type = Keyword.get(opts, :event_type, :virtual)
    other_owner = Generator.generate(Generator.user())

    other_group =
      Generator.generate(
        Generator.group(
          owner_id: other_owner.id,
          is_public: true,
          time_zone: time_zone,
          actor: other_owner
        )
      )

    base_attrs =
      case event_type do
        :virtual ->
          [
            event_type: :virtual,
            virtual_link: "https://meet.example.com/stray"
          ]

        :in_person ->
          location =
            Generator.generate(
              Generator.group_location(
                group_id: other_group.id,
                time_zone: time_zone,
                actor: other_owner
              )
            )

          [
            event_type: :in_person,
            group_location_id: location.id,
            physical_location: location.address
          ]
      end

    stray =
      Generator.generate(
        Generator.huddl(
          Keyword.merge(
            [
              title: "Stray huddl",
              group_id: other_group.id,
              actor: other_owner,
              date: Date.add(Generator.eastern_today(), 3)
            ],
            base_attrs
          )
        )
      )
      |> Ash.Seed.update!(%{huddl_template_id: template.id})

    %{owner: other_owner, group: other_group, stray: stray}
  end

  test "loading :huddl_template on a stray huddl returns nil even for a public group or without authorization" do
    %{first: public_first, template: public_template} = build_series(is_public: true)
    %{owner: other_owner, stray: public_stray} = build_stray(public_template)

    %{template: private_template} = build_series(is_public: false)
    %{owner: other_owner2, stray: private_stray} = build_stray(private_template)

    assert Ash.load!(public_stray, :huddl_template, actor: other_owner).huddl_template == nil
    assert Ash.load!(public_stray, :huddl_template, authorize?: false).huddl_template == nil

    assert Ash.load!(private_stray, :huddl_template, actor: other_owner2).huddl_template == nil
    assert Ash.load!(private_stray, :huddl_template, authorize?: false).huddl_template == nil

    # Mixed batch load sharing the same huddl_template_id attaches the template
    # only to the home group's huddl.
    [loaded_home, loaded_stray] =
      Ash.load!([public_first, public_stray], :huddl_template, authorize?: false)

    assert loaded_home.huddl_template.id == public_template.id
    assert loaded_stray.huddl_template == nil
  end

  test "direct read of a private group's template is denied to another group's organizer carrying a stray link" do
    %{template: private_template} = build_series(is_public: false)
    %{owner: other_owner} = build_stray(private_template)

    assert {:error, _} = Ash.get(HuddlTemplate, private_template.id, actor: other_owner)
  end

  test "creating a huddl with another group's series_template_id is refused" do
    %{template: template} = build_series(is_public: true)
    other_owner = Generator.generate(Generator.user())

    other_group =
      Generator.generate(Generator.group(owner_id: other_owner.id, actor: other_owner))

    starts_at = DateTime.add(DateTime.utc_now(), 3, :day)

    assert {:error, _error} =
             Huddl
             |> Ash.Changeset.for_create(
               :create,
               %{
                 title: "Cross-group attempt",
                 group_id: other_group.id,
                 event_type: :virtual,
                 virtual_link: "https://meet.example.com/cross",
                 starts_at: starts_at,
                 ends_at: DateTime.add(starts_at, 1, :hour)
               },
               actor: other_owner,
               private_arguments: %{series_template_id: template.id}
             )
             |> Ash.create()
  end

  test "switching a stray huddl to virtual uses its own group's time zone, not the other group's template" do
    %{template: pacific_template} =
      build_series(is_public: false, time_zone: "America/Los_Angeles")

    %{owner: other_owner, stray: stray} =
      build_stray(pacific_template, time_zone: "America/New_York", event_type: :in_person)

    updated =
      Communities.update_huddl!(
        stray,
        %{event_type: :virtual, virtual_link: "https://meet.example.com/switched"},
        actor: other_owner
      )

    assert updated.time_zone == "America/New_York"
  end

  test "edit-all on a stray huddl behaves as a one-off while the home group can still edit its series" do
    %{owner: owner, first: first, template: template} = build_series(is_public: true)
    %{owner: other_owner, group: other_group, stray: stray} = build_stray(template)

    series_before =
      [first | RecurrenceHelper.future_instances(first)]
      |> Enum.sort_by(& &1.starts_at, DateTime)

    # Editing the stray with edit_type: "all" updates only the stray huddl itself.
    assert {:ok, updated_stray} =
             Communities.update_huddl(
               stray,
               %{
                 title: "Edited stray only",
                 edit_type: "all",
                 frequency: "monthly",
                 repeat_until: Date.add(Generator.eastern_today(), 60)
               },
               actor: other_owner
             )

    assert updated_stray.title == "Edited stray only"

    schedule_fields = [
      :repeat_until,
      :interval,
      :unit,
      :starts_at_local,
      :ends_at_local,
      :time_zone
    ]

    assert Ash.get!(HuddlTemplate, template.id, authorize?: false) |> Map.take(schedule_fields) ==
             Map.take(template, schedule_fields)

    # No extra huddlz created in the stray's group.
    other_group_huddlz =
      Huddl |> Ash.Query.filter(group_id == ^other_group.id) |> Ash.read!(authorize?: false)

    assert Enum.map(other_group_huddlz, & &1.id) == [stray.id]

    # Victim series is completely untouched.
    series_after =
      [Ash.get!(Huddl, first.id, authorize?: false) | RecurrenceHelper.future_instances(first)]
      |> Enum.sort_by(& &1.starts_at, DateTime)

    assert Enum.map(
             series_after,
             &Map.take(&1, [:id, :title, :starts_at, :ends_at, :cancelled_at])
           ) ==
             Enum.map(
               series_before,
               &Map.take(&1, [:id, :title, :starts_at, :ends_at, :cancelled_at])
             )

    # Home group can still edit its own series as a whole without touching the stray.
    attendee = Generator.generate(Generator.user())
    [second | _] = RecurrenceHelper.future_instances(first)
    Communities.rsvp_huddl!(second, actor: attendee)

    assert {:ok, _} =
             Communities.update_huddl(
               first,
               %{
                 title: "Home group updated",
                 edit_type: "all",
                 frequency: "weekly",
                 repeat_until: DateTime.to_date(template.repeat_until)
               },
               actor: owner
             )

    assert Ash.get!(Huddl, second.id, authorize?: false).title == "Home group updated"
    assert Ash.get!(Huddl, stray.id, authorize?: false).title == "Edited stray only"
  end

  test "RegenerateRecurringSeries on a stray huddl is a no-op" do
    %{first: first, template: template} = build_series(is_public: false)
    %{group: other_group, stray: stray} = build_stray(template)

    victim_ids_before =
      [first | RecurrenceHelper.future_instances(first)] |> Enum.map(& &1.id) |> Enum.sort()

    assert :ok =
             RegenerateRecurringSeries.perform(%Oban.Job{args: %{"huddl_id" => stray.id}})

    victim_ids_after =
      [first | RecurrenceHelper.future_instances(first)] |> Enum.map(& &1.id) |> Enum.sort()

    assert victim_ids_after == victim_ids_before

    other_group_huddlz =
      Huddl |> Ash.Query.filter(group_id == ^other_group.id) |> Ash.read!(authorize?: false)

    assert Enum.map(other_group_huddlz, & &1.id) == [stray.id]
  end

  test "deleting a group with a recurring series succeeds cleanly" do
    %{owner: owner, group: group, template: template} = build_series(is_public: false)
    %{stray: stray} = build_stray(template)

    assert :ok = Communities.destroy_group(group, actor: owner)
    assert {:error, _} = Ash.get(HuddlTemplate, template.id, authorize?: false)
    assert Ash.get!(Huddl, stray.id, authorize?: false).huddl_template_id == nil
  end
end
