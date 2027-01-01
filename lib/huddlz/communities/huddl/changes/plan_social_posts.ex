defmodule Huddlz.Communities.Huddl.Changes.PlanSocialPosts do
  @moduledoc """
  Keeps a huddl's social posts in step with it once the action commits:
  planned on each connection's social schedule while it can be posted,
  moved with its start, and dropped once it cannot (see
  `Huddlz.Social.Schedule`). A huddl that has just gone public is also
  announced to the connections that post when a huddl is published; a new
  series is announced once, by its first huddl, rather than date by date.

  A huddl that has already been posted to a connection and is then
  cancelled or moved gets one follow-up there saying so, whatever the
  schedule.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl
  alias Huddlz.Social.Schedule

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, huddl ->
      :ok = Schedule.plan_huddl(huddl)
      :ok = announce(changeset, huddl)
      :ok = follow_up(changeset.context, huddl)
      {:ok, huddl}
    end)
  end

  defp announce(changeset, huddl) do
    cond do
      not published_now?(changeset, huddl) ->
        :ok

      # `PublishSeries` announces the series once all its dates are public.
      Map.has_key?(changeset.context, :whole_series?) ->
        :ok

      one_off?(huddl) ->
        Schedule.announce(huddl, :when_published)

      series_published?(changeset) ->
        Schedule.announce(huddl, :series)

      true ->
        :ok
    end
  end

  # A huddl is in a series when its own group has that series. The id on its
  # row does not say so.
  defp one_off?(huddl) do
    huddl
    |> Ash.load!(:huddl_template, authorize?: false)
    |> Map.fetch!(:huddl_template)
    |> is_nil()
  end

  defp follow_up(%{lifecycle_transition: :cancelled}, huddl),
    do: Schedule.follow_up(huddl, :cancelled)

  defp follow_up(%{rescheduled_from: previous}, huddl),
    do: Schedule.follow_up(huddl, :moved, previous)

  defp follow_up(_context, _huddl), do: :ok

  # A series goes public when it is created published, or when a drafted
  # date of it is published; its generated dates never announce themselves.
  # `Schedule.announce/2` posts a series once per connection.
  defp series_published?(%{action_type: :create} = changeset),
    do: Ash.Changeset.get_argument(changeset, :is_recurring) == true

  defp series_published?(_changeset), do: true

  defp published_now?(%{action_type: :create}, huddl), do: Huddl.published?(huddl)

  defp published_now?(changeset, _huddl),
    do: changeset.context[:lifecycle_transition] == :published
end
