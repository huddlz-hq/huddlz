defmodule Huddlz.Communities.Huddl.GeneratedDate do
  @moduledoc """
  A scheduled start already supplied by a series. Remember it independently
  of the huddl's current start so retrying generation respects a later move
  or cancellation. Whole-series edits can intentionally schedule the date again.
  """
  use Ecto.Schema
  import Ecto.Query

  alias Huddlz.Communities.Group
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Repo

  @primary_key false
  schema "huddl_series_dates" do
    field :huddl_template_id, Ecto.UUID, primary_key: true
    field :starts_at, :utc_datetime, primary_key: true
  end

  def generate_once!(template, starts_at, still_scheduled?, generate) do
    {:ok, result} =
      Repo.transact(fn ->
        # Series edits hold the group lock before recording their dates.
        # Read the schedule in a new statement after acquiring that lock so
        # an edit committed while we waited is visible.
        Repo.one!(
          from g in Group,
            where: g.id == ^template.group_id,
            select: g.id,
            lock: "FOR NO KEY UPDATE"
        )

        current = Repo.get!(HuddlTemplate, template.id)

        if still_scheduled?.(current) and record(template.id, [starts_at]) == 1 and
             not scheduled?(template, starts_at) do
          :ok = generate.()
          {:ok, :ok}
        else
          {:ok, :skipped}
        end
      end)

    result
  end

  def recorded?(template_id, starts_at) do
    Repo.exists?(
      from d in __MODULE__,
        where: d.huddl_template_id == ^template_id and d.starts_at == ^starts_at
    )
  end

  def recorded(template_id) do
    Repo.all(
      from d in __MODULE__, where: d.huddl_template_id == ^template_id, select: d.starts_at
    )
  end

  def all_recorded?(template_id, starts) do
    query =
      from d in __MODULE__, where: d.huddl_template_id == ^template_id and d.starts_at in ^starts

    Repo.aggregate(query, :count) == length(starts)
  end

  def record(template_id, starts) do
    rows = Enum.map(starts, &%{huddl_template_id: template_id, starts_at: &1})
    {inserted, _} = Repo.insert_all(__MODULE__, rows, on_conflict: :nothing)
    inserted
  end

  defp scheduled?(template, starts_at) do
    Repo.exists?(
      from h in Huddl,
        where:
          h.huddl_template_id == ^template.id and
            h.group_id == ^template.group_id and h.starts_at == ^starts_at
    )
  end
end
