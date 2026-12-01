defmodule HuddlzWeb.HuddlLive.AnotherGroupsSeriesTest do
  @moduledoc """
  A recurring series belongs to one group. A huddl whose row names a series
  of another group (no action writes one) is shown to its organizer as the
  one-off it is: the other group's schedule appears nowhere.
  """

  use HuddlzWeb.ConnCase, async: true

  setup do
    today = Huddlz.Generator.eastern_today()
    series_owner = generate(user())
    series_group = generate(group(owner_id: series_owner.id, actor: series_owner))

    in_series =
      generate(
        huddl(
          title: "Thursday pairing",
          group_id: series_group.id,
          actor: series_owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/pairing",
          date: Date.add(today, 7),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(today, 21)
        )
      )

    owner = generate(user())
    group = generate(group(owner_id: owner.id, actor: owner))

    huddl =
      generate(
        huddl(
          title: "Lunchtime check-in",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/lunch",
          date: Date.add(today, 3)
        )
      )
      |> Ash.Seed.update!(%{huddl_template_id: in_series.huddl_template_id})

    %{
      series_owner: series_owner,
      series_group: series_group,
      in_series: in_series,
      owner: owner,
      group: group,
      huddl: huddl
    }
  end

  test "the organizer's huddlz list shows it without a series", context do
    %{conn: conn, owner: owner, group: group, huddl: huddl} = context

    conn
    |> login(owner)
    |> visit(~p"/organize/#{group.slug}/huddlz")
    |> assert_has("#organize-huddl-#{huddl.id}", text: "Lunchtime check-in")
    |> refute_has("#organize-huddl-#{huddl.id}", text: "Weekly")
    |> refute_has("#organize-huddl-#{huddl.id}", text: "until")
    |> refute_has("#organize-huddl-#{huddl.id} a", text: "Edit series")

    # The series' own organizer still sees its schedule.
    %{series_owner: series_owner, series_group: series_group, in_series: in_series} = context

    build_conn()
    |> login(series_owner)
    |> visit(~p"/organize/#{series_group.slug}/huddlz")
    |> assert_has("#organize-huddl-#{in_series.id}", text: "Weekly")
    |> assert_has("#organize-huddl-#{in_series.id} a", text: "Edit series")
  end

  test "its edit form offers no series to edit", %{
    conn: conn,
    owner: owner,
    group: group,
    huddl: huddl
  } do
    conn
    |> login(owner)
    |> visit(~p"/groups/#{group.slug}/huddlz/#{huddl.id}/edit?edit_type=all")
    |> assert_has("h1", text: "Editing Lunchtime check-in")
    |> refute_has("button", text: "Whole series")
    |> refute_has("*", text: "Editing every upcoming date")
    |> refute_has("label", text: "Frequency")
    |> refute_has("label", text: "Repeat until")
  end

  test "deleting it says nothing of other dates", %{
    conn: conn,
    owner: owner,
    group: group,
    in_series: in_series
  } do
    draft =
      generate(
        huddl(
          title: "Friday retro",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/retro",
          draft: true
        )
      )
      |> Ash.Seed.update!(%{huddl_template_id: in_series.huddl_template_id})

    conn
    |> login(owner)
    |> visit(~p"/groups/#{group.slug}/huddlz/#{draft.id}")
    |> click_button("Delete huddl")
    |> assert_has("#delete-huddl-modal", text: "Delete this huddl?")
    |> refute_has("#delete-huddl-modal", text: "occurrence")
    |> refute_has("#delete-huddl-modal", text: "series")
  end

  test "a date with no stored series home appears as a one-off on every organizer page", %{
    conn: conn,
    series_owner: series_owner,
    series_group: series_group,
    in_series: in_series
  } do
    Huddlz.Repo.query!("UPDATE huddl_templates SET group_id = NULL WHERE id = $1", [
      Ecto.UUID.dump!(in_series.huddl_template_id)
    ])

    session = login(conn, series_owner)

    session
    |> visit(~p"/organize/#{series_group.slug}/huddlz")
    |> assert_has("#organize-huddl-#{in_series.id}", text: "Thursday pairing")
    |> refute_has("#organize-huddl-#{in_series.id}", text: "Weekly")
    |> refute_has("#organize-huddl-#{in_series.id} a", text: "Edit series")

    session
    |> visit(~p"/groups/#{series_group.slug}/huddlz/#{in_series.id}/edit?edit_type=all")
    |> assert_has("h1", text: "Editing Thursday pairing")
    |> refute_has("*", text: "Editing every upcoming date")
    |> refute_has("label", text: "Frequency")

    session
    |> visit(~p"/groups/#{series_group.slug}/huddlz/new?#{[copy: in_series.id]}")
    |> assert_has("#copy-notice", text: "Thursday pairing")
    |> refute_has("*", text: "was part of a weekly series")

    session
    |> visit(~p"/groups/#{series_group.slug}/huddlz/#{in_series.id}")
    |> assert_has("h1", text: "Thursday pairing")

    # None of those pages gave the series a stored group.
    assert %{rows: [[nil]]} =
             Huddlz.Repo.query!("SELECT group_id FROM huddl_templates WHERE id = $1", [
               Ecto.UUID.dump!(in_series.huddl_template_id)
             ])
  end

  test "copying it says nothing of a series", %{
    conn: conn,
    owner: owner,
    group: group,
    huddl: huddl
  } do
    conn
    |> login(owner)
    |> visit(~p"/groups/#{group.slug}/huddlz/new?#{[copy: huddl.id]}")
    |> assert_has("#copy-notice", text: "Copied from “Lunchtime check-in”")
    |> refute_has("*", text: "was part of")
    |> refute_has("*", text: "weekly series")
  end
end
