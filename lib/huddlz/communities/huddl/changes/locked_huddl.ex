defmodule Huddlz.Communities.Huddl.Changes.LockedHuddl do
  @moduledoc """
  Loads the current huddl row for trusted attendance and capacity changes.

  The internal read deliberately bypasses viewer visibility filtering and must
  only be called with authorization disabled from a resource change.
  """

  alias Huddlz.Communities.Huddl

  require Ash.Query

  @spec fetch(Ecto.UUID.t(), term()) ::
          {:ok, Huddl.t() | nil} | {:error, Ash.Error.t()}
  def fetch(huddl_id, load \\ []) do
    query =
      Huddl
      |> Ash.Query.for_read(:get_for_mutation, %{id: huddl_id})
      |> Ash.Query.lock("FOR UPDATE")

    with {:ok, %Huddl{} = huddl} <- Ash.read_one(query, authorize?: false) do
      # A count in the locking query can use a snapshot taken before waiting
      # for another RSVP to commit. Load it only after acquiring the row lock.
      Ash.load(huddl, load, authorize?: false)
    end
  end

  @doc """
  Like `fetch/2`, for changes to attendance. Attendance closes when the huddl
  ends or stops being published, and the policy that says so ran before the
  row was locked, so the locked row is checked again.
  """
  @spec fetch_open(Ecto.UUID.t(), term()) ::
          {:ok, Huddl.t() | nil} | {:error, Ash.Error.t()}
  def fetch_open(huddl_id, load \\ []) do
    with {:ok, %Huddl{} = huddl} <- fetch(huddl_id, load) do
      if open?(huddl), do: {:ok, huddl}, else: {:ok, nil}
    end
  end

  defp open?(%Huddl{published_at: %DateTime{}, cancelled_at: nil, ends_at: ends_at}),
    do: DateTime.after?(ends_at, DateTime.utc_now())

  defp open?(_huddl), do: false

  @doc """
  Locks several huddlz at once, in id order, for a change that will go on to
  touch each of them. Every path that holds more than one huddl takes them in
  this order (releasing a person's spots, editing a whole series, closing a
  group or an account), so no two of them can each hold a huddl the other is
  waiting for.
  """
  @spec hold_in_order(Ash.Query.t()) :: [Ecto.UUID.t()]
  def hold_in_order(%Ash.Query{} = huddlz) do
    # Chosen first, then locked by id alone: a locking read that reached
    # through the group or the attendees would lock those rows too.
    ids = huddlz |> Ash.Query.select(:id) |> Ash.read!(authorize?: false) |> Enum.map(& &1.id)

    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select(:id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  @spec add_read_error(Ash.Changeset.t(), {:ok, nil} | {:error, Ash.Error.t()}) ::
          Ash.Changeset.t()
  def add_read_error(changeset, {:ok, nil}) do
    Ash.Changeset.add_error(changeset, "This huddl is no longer available")
  end

  def add_read_error(changeset, {:error, error}) do
    Ash.Changeset.add_error(changeset, error)
  end
end
