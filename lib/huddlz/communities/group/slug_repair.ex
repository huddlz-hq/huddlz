defmodule Huddlz.Communities.Group.SlugRepair do
  @moduledoc """
  Rewrites group slugs that break the slug rule: lowercase letters, digits
  and hyphens only, 1 to 255 characters, and not "new", which is the address
  of the page that creates a group.

  A broken slug is lowercased, every run of other characters becomes one
  hyphen, hyphens at either end are dropped and the result is cut to 255
  characters; a slug with nothing left becomes "group". If that is taken (or
  is "new"), the first eight characters of the group's id are appended, then
  its whole id, then the id and a counter until one is free. Groups are
  handled oldest first, and a second run finds nothing to change.

  Each group is settled in a short transaction of its own, so nothing is
  held between groups: its row is locked, its slug is replaced only if it is
  still the broken one that was read (an owner's own edit in the meantime
  stands) and only with a slug that is free. If the new slug is being claimed
  by someone else at that moment the repair does not wait for them while
  holding the row: it lets go and tries the next candidate. No lock is taken
  on the table, and writes to other groups are never held up.

  The `repair_group_slugs` migration runs this once. The rule is enforced
  whenever a slug is set, but servers of the previous release keep running
  for a short while after the migration and do not check, so the same repair
  also runs as a job at boot and once a day; it reads once and writes
  nothing on any day there is nothing to repair. The job's line in the Oban
  crontab can go in a later release.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  @max_length 255

  @impl Oban.Worker
  def perform(%Oban.Job{}), do: run(Huddlz.Repo)

  @spec run(module()) :: :ok
  def run(repo) do
    for [id, slug] <- broken(repo), do: settle(repo, id, slug)
    :ok
  end

  defp broken(repo) do
    repo.query!("""
    SELECT id, slug FROM groups
    WHERE slug !~ '^[a-z0-9-]+$' OR char_length(slug) > #{@max_length} OR slug = 'new'
    ORDER BY created_at, id
    """).rows
  end

  defp settle(repo, id, slug) do
    slug
    |> base()
    |> candidates(Ecto.UUID.load!(id))
    |> Enum.find(&(claim(repo, id, slug, &1) != :taken))
  end

  defp base(slug) do
    cleaned =
      slug
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> cut(@max_length)

    if cleaned == "", do: "group", else: cleaned
  end

  defp candidates(base, id) do
    first = if base == "new", do: [], else: [base]
    short = cut(base, @max_length - 9) <> "-" <> String.slice(id, 0, 8)
    whole = cut(base, @max_length - 37) <> "-" <> id

    counted =
      Stream.map(Stream.iterate(3, &(&1 + 1)), fn n ->
        cut(base, @max_length - 48) <> "-" <> id <> "-" <> Integer.to_string(n)
      end)

    Stream.concat(first ++ [short, whole], counted)
  end

  defp cut(text, length), do: text |> String.slice(0, length) |> String.trim_trailing("-")

  # The group's row is locked first, with nothing else held, so waiting for
  # an owner who is editing it cannot be part of a cycle; the slug is replaced
  # only if it is still the broken one that was read. The write then has to
  # enter the slug's unique index, and there it must not wait long: someone
  # creating a group may hold the same slug, uncommitted, while waiting on a
  # third transaction that wants this row. So the wait is cut short, the row
  # is let go, and the next candidate is tried.
  @claim_wait "50ms"

  defp claim(repo, id, slug, candidate) do
    case repo.transaction(fn -> claim_locked(repo, id, slug, candidate) end) do
      {:ok, outcome} -> outcome
      {:error, :taken} -> :taken
    end
  end

  defp claim_locked(repo, id, slug, candidate) do
    case repo.query!("SELECT slug FROM groups WHERE id = $1 FOR UPDATE", [id]).rows do
      [[^slug]] -> write(repo, id, candidate)
      _changed_or_gone -> :changed_elsewhere
    end
  end

  defp write(repo, id, candidate) do
    repo.query!("SET LOCAL lock_timeout = '#{@claim_wait}'")

    result =
      repo.query(
        """
        UPDATE groups
        SET slug = $1, updated_at = (now() AT TIME ZONE 'utc')
        WHERE id = $2 AND NOT EXISTS (SELECT 1 FROM groups WHERE slug = $1 AND id <> $2)
        """,
        [candidate, id]
      )

    case result do
      {:ok, %{num_rows: 1}} ->
        repo.query!("SET LOCAL lock_timeout = DEFAULT")
        :settled

      {:ok, %{num_rows: 0}} ->
        repo.rollback(:taken)

      # Claimed, or being claimed, by someone else.
      {:error, %Postgrex.Error{postgres: %{code: code}}}
      when code in [:unique_violation, :lock_not_available] ->
        repo.rollback(:taken)

      {:error, error} ->
        raise error
    end
  end
end
