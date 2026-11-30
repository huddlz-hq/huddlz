defmodule Huddlz.Communities.Huddl.Changes.LockedHuddl do
  @moduledoc """
  Loads the current huddl row for trusted attendance and capacity changes.

  The internal read deliberately bypasses viewer visibility filtering and must
  only be called with authorization disabled from a resource change.
  """

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee.Checks.OpenToActor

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

  @doc """
  Like `fetch_open/2`, for taking a spot. The policy that found the huddl open
  to this person also ran before the locks were held, and their membership
  may have ended since. The action already holds the group's row lock, which
  every end of a membership takes first, so what is read here is settled:
  no membership can end between this check and the spot being committed.
  """
  @spec fetch_open_to(Ecto.UUID.t(), Ecto.UUID.t(), term()) ::
          {:ok, Huddl.t() | nil} | {:error, Ash.Error.t()}
  def fetch_open_to(huddl_id, user_id, load \\ []) do
    with {:ok, %Huddl{} = huddl} <- fetch_open(huddl_id, load) do
      if OpenToActor.open_to?(huddl_id, user_id), do: {:ok, huddl}, else: {:ok, nil}
    end
  end

  defp open?(%Huddl{published_at: %DateTime{}, cancelled_at: nil, ends_at: ends_at}),
    do: DateTime.after?(ends_at, DateTime.utc_now())

  defp open?(_huddl), do: false

  @spec add_read_error(Ash.Changeset.t(), {:ok, nil} | {:error, Ash.Error.t()}) ::
          Ash.Changeset.t()
  def add_read_error(changeset, {:ok, nil}) do
    Ash.Changeset.add_error(changeset, "This huddl is no longer available")
  end

  def add_read_error(changeset, {:error, error}) do
    Ash.Changeset.add_error(changeset, error)
  end
end
