defmodule Huddlz.Communities.Huddl.Changes.TransitionLifecycle do
  @moduledoc """
  Serializes publish and cancellation transitions on the huddl row.

  Repeating the transition is a successful no-op. The context flag is consumed
  by notification changes so retries and concurrent submissions fan out once.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl

  @impl true
  def init(opts) do
    case Keyword.fetch(opts, :to) do
      {:ok, target} when target in [:published, :cancelled] -> {:ok, opts}
      _ -> {:error, "expected :to to be :published or :cancelled"}
    end
  end

  @impl true
  def change(changeset, opts, context) do
    target = Keyword.fetch!(opts, :to)
    actor_id = context.actor && context.actor.id
    Ash.Changeset.before_action(changeset, &transition(&1, target, actor_id))
  end

  defp transition(changeset, target, actor_id) do
    current = lock_huddl!(changeset.data.id)
    apply_transition(changeset, current, target, actor_id)
  end

  # A cancelled huddl keeps its publication, so cancellation is matched first.
  defp apply_transition(changeset, %{cancelled_at: %DateTime{}} = current, :cancelled, _actor_id),
    do: reflect_current_lifecycle(changeset, current)

  defp apply_transition(changeset, %{cancelled_at: %DateTime{}}, :published, _actor_id) do
    Ash.Changeset.add_error(changeset, "A cancelled huddl cannot be published.")
  end

  defp apply_transition(changeset, %{published_at: nil} = draft, :published, actor_id) do
    if DateTime.after?(draft.ends_at, DateTime.utc_now()) do
      now = DateTime.utc_now()

      changeset
      |> Ash.Changeset.force_change_attributes(%{
        published_at: now,
        published_by_id: actor_id,
        reminded_at: now
      })
      |> Ash.Changeset.put_context(:lifecycle_transition, :published)
    else
      Ash.Changeset.add_error(
        changeset,
        "This huddl has already ended. Move it to a future time before publishing."
      )
    end
  end

  defp apply_transition(changeset, %{published_at: nil}, :cancelled, _actor_id) do
    Ash.Changeset.add_error(changeset, "Delete an unpublished draft instead of cancelling it.")
  end

  defp apply_transition(changeset, published, :published, _actor_id),
    do: reflect_current_lifecycle(changeset, published)

  defp apply_transition(changeset, published, :cancelled, actor_id) do
    cancel_before_end(changeset, published, actor_id)
  end

  defp cancel_before_end(changeset, huddl, actor_id) do
    if Huddl.cancellable?(huddl) do
      apply_cancellation(changeset, actor_id)
    else
      Ash.Changeset.add_error(changeset, "A completed huddl cannot be cancelled.")
    end
  end

  defp apply_cancellation(changeset, actor_id) do
    changeset
    |> Ash.Changeset.force_change_attribute(:cancelled_at, DateTime.utc_now())
    |> Ash.Changeset.force_change_attribute(:cancelled_by_id, actor_id)
    |> Ash.Changeset.force_change_attribute(
      :cancellation_reason,
      normalize_reason(Ash.Changeset.get_argument(changeset, :cancellation_reason))
    )
    |> Ash.Changeset.put_context(:lifecycle_transition, :cancelled)
  end

  defp reflect_current_lifecycle(changeset, current) do
    Enum.reduce(
      [
        :published_at,
        :published_by_id,
        :cancelled_at,
        :cancelled_by_id,
        :cancellation_reason
      ],
      changeset,
      fn attribute, changeset ->
        Ash.Changeset.force_change_attribute(changeset, attribute, Map.fetch!(current, attribute))
      end
    )
  end

  defp lock_huddl!(huddl_id) do
    Huddl
    |> Ash.Query.for_read(:get_for_lifecycle_transition, %{id: huddl_id})
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read_one!(authorize?: false)
  end

  defp normalize_reason(reason) when is_binary(reason) do
    case String.trim(reason) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_reason(_reason), do: nil
end
