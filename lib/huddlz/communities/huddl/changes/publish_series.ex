defmodule Huddlz.Communities.Huddl.Changes.PublishSeries do
  @moduledoc """
  Publishes every other draft date of the huddl's series with it. Dates that
  have ended or were cancelled stay as they are.

  The group and its social channels hear once about all of them, not once per
  date: as a new series, or as more dates when some were published before.

  The dates of a new series are added in the background. Until they are all
  there the action refuses, so none is left behind as a draft.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.NotifyNewInGroup
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Social.Schedule

  require Ash.Query

  @impl true
  def change(changeset, _opts, context) do
    if Ash.load!(changeset.data, :in_series, authorize?: false).in_series do
      changeset
      |> Ash.Changeset.put_context(:whole_series?, true)
      |> Ash.Changeset.before_action(&require_every_date/1)
      |> Ash.Changeset.after_action(&publish_rest(&1, &2, context.actor))
    else
      changeset
    end
  end

  defp require_every_date(%{data: huddl} = changeset) do
    if RegenerateRecurringSeries.pending?(huddl.huddl_template_id) do
      Ash.Changeset.add_error(changeset,
        field: :whole_series,
        message: "The dates of this series are still being added. Try again in a moment."
      )
    else
      changeset
    end
  end

  # The huddl is read again with its other dates, and returned for the changes
  # that follow: someone may have edited it before they were all locked.
  defp publish_rest(changeset, huddl, actor) do
    {published, drafts} = huddl |> dates() |> Enum.split_with(&Huddl.published?/1)
    {[huddl], published} = Enum.split_with(published, &(&1.id == huddl.id))

    added =
      drafts
      |> Enum.filter(&DateTime.after?(&1.ends_at, DateTime.utc_now()))
      |> Enum.map(&publish!(&1, changeset))

    {added, published} =
      if changeset.context[:lifecycle_transition] == :published,
        do: {[huddl | added], published},
        else: {added, [huddl | published]}

    added = Enum.sort_by(added, & &1.starts_at, DateTime)
    with :ok <- announce(added, published, actor), do: {:ok, huddl}
  end

  defp announce(added, published, actor) do
    Enum.each(added, &Schedule.announce(&1, :series))

    if published == [],
      do: NotifyNewInGroup.announce_series(hd(added), actor),
      else: NotifyNewInGroup.announce_more_dates(added, actor)
  end

  defp dates(huddl) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(
      group_id == ^huddl.group_id and huddl_template_id == ^huddl.huddl_template_id
    )
    |> Ash.read!(authorize?: false)
  end

  defp publish!(draft, changeset) do
    opts = Huddlz.Audit.nested_opts(changeset)

    draft
    |> Ash.Changeset.new()
    |> Ash.Changeset.set_context(%{whole_series?: true})
    |> Ash.Changeset.for_update(:publish, %{}, opts)
    |> Ash.update!()
  end
end
