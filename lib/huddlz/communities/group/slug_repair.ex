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

  ## Locking

  When there is something to repair, the repair first takes the groups table
  in `EXCLUSIVE` mode and does everything under it. It asks for that lock
  while holding nothing, so its wait cannot be part of a cycle; and once it
  has the lock nobody else holds a row of the table, a half-made group or an
  unfinished claim on a slug, so the repair never waits again: it reads what
  is committed and writes. Reads are not held up.

  Writers wait while the repair waits for the lock and while it works, so the
  wait is short by rule: if the table is not free within half a second the
  attempt is abandoned with `{:error, :busy}` and nothing is changed. The
  job snoozes for a minute up to four times. Continued contention consumes
  ordinary Oban attempts and records the reason. The migration retries independently.

  The `repair_group_slugs` migration runs this once. The rule is enforced
  whenever a slug is set, but servers of the previous release keep running
  for a short while after the migration and do not check, so the same repair
  also runs as a job at boot and once a day; it reads once and takes no lock
  on any day there is nothing to repair. The job's line in the Oban crontab
  can go in a later release.
  """
  use Oban.Worker,
    queue: :default,
    max_attempts: 5,
    unique: [fields: [:worker], period: :infinity, states: :incomplete]

  @max_length 255
  @lock_wait "500ms"
  @repair_timeout :timer.minutes(2)
  @max_busy_snoozes 4

  @broken "slug !~ '^[a-z0-9-]+$' OR char_length(slug) > #{@max_length} OR slug = 'new'"

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(5)

  @impl Oban.Worker
  def perform(%Oban.Job{meta: meta}) do
    case run(Huddlz.Repo) do
      :ok -> :ok
      {:error, :busy} -> retry_busy(meta)
    end
  end

  # Oban restores the attempt on snooze and persists the count in job metadata.
  defp retry_busy(%{"snoozed" => count}) when count >= @max_busy_snoozes,
    do: {:error, "groups table stayed busy after #{@max_busy_snoozes} snoozes"}

  defp retry_busy(_meta), do: {:snooze, 60}

  @spec run(module()) :: :ok | {:error, :busy}
  def run(repo) do
    if anything_broken?(repo), do: repair(repo), else: :ok
  end

  defp anything_broken?(repo) do
    match?(
      %{rows: [[true]]},
      repo.query!("SELECT EXISTS (SELECT 1 FROM groups WHERE #{@broken})", [],
        timeout: @repair_timeout
      )
    )
  end

  defp repair(repo) do
    case repo.transaction(fn -> under_lock(repo) end, timeout: @repair_timeout) do
      {:ok, :ok} -> :ok
      {:error, :busy} -> {:error, :busy}
    end
  end

  # The wait for the table is bounded for this transaction only: the setting
  # is put back as it was found, which matters when the caller's own
  # transaction surrounds this one.
  defp under_lock(repo) do
    %{rows: [[wait_before]]} = repo.query!("SELECT current_setting('lock_timeout')")
    repo.query!("SELECT set_config('lock_timeout', $1, true)", [@lock_wait])

    case repo.query("LOCK TABLE groups IN EXCLUSIVE MODE") do
      {:ok, _} ->
        repo.query!("SELECT set_config('lock_timeout', $1, true)", [wait_before])
        rewrite_slugs(repo)

      {:error, %Postgrex.Error{postgres: %{code: :lock_not_available}}} ->
        repo.rollback(:busy)

      {:error, error} ->
        raise error
    end
  end

  defp rewrite_slugs(repo) do
    # Every replacement is valid, so only valid stored slugs and earlier
    # replacements can occupy a candidate. The table lock keeps this set current.
    %{rows: valid} =
      repo.query!("SELECT slug FROM groups WHERE NOT (#{@broken})", [], timeout: @repair_timeout)

    occupied = MapSet.new(valid, fn [slug] -> slug end)

    broken =
      repo.query!("SELECT id, slug FROM groups WHERE #{@broken} ORDER BY created_at, id", [],
        timeout: @repair_timeout
      )

    {changes, _occupied} = Enum.map_reduce(broken.rows, occupied, &choose_slug/2)
    {ids, slugs} = Enum.unzip(changes)

    repo.query!(
      """
      UPDATE groups AS g SET slug = repair.slug, updated_at = (now() AT TIME ZONE 'utc')
      FROM unnest($1::uuid[], $2::text[]) AS repair(id, slug)
      WHERE g.id = repair.id
      """,
      [ids, slugs],
      timeout: @repair_timeout,
      log: false
    )

    :ok
  end

  defp choose_slug([id, slug], occupied) do
    candidate =
      slug
      |> base()
      |> candidates(Ecto.UUID.load!(id))
      |> Enum.find(&(not MapSet.member?(occupied, &1)))

    {{id, candidate}, MapSet.put(occupied, candidate)}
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
end
