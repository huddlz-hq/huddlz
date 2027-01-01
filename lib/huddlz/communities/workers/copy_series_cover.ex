defmodule Huddlz.Communities.Workers.CopySeriesCover do
  @moduledoc """
  Puts the cover chosen for a whole series on its later dates. Each date gets
  its own copy of the files, which takes too long to do while the organizer
  saves. A retry copies them again.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.RecurrenceHelper

  require Ash.Query

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(25)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"huddl_id" => huddl_id}}) do
    Huddl
    |> Ash.Query.for_read(:get_for_recurrence, %{id: huddl_id})
    |> Ash.Query.filter(in_series)
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> :ok
      huddl -> RecurrenceHelper.copy_cover_to_later_dates(huddl)
    end
  end
end
