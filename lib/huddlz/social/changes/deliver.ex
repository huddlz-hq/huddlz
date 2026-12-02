defmodule Huddlz.Social.Changes.Deliver do
  @moduledoc """
  Sends a scheduled social post through its connection and records the
  result. A post its connection can no longer make (paused, needing
  reconnecting), about a huddl that can no longer be posted, or picked up
  long after its moment is skipped: posts are never sent late.

  A platform that refuses the post outright marks the post not sent and the
  connection as needing reconnecting, and the group owner is emailed once.
  An explicit temporary refusal retries with backoff. An interrupted or
  unacknowledged handoff stays recorded as not sent.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.{Huddl, SocialConnection, SocialPost}
  alias Huddlz.Communities.SocialConnection.Kind
  alias Huddlz.Notifications
  alias Huddlz.Repo
  alias Huddlz.Social
  alias Huddlz.Social.{Post, Schedule}

  # How late a post may still go out, for a queue that falls behind.
  @grace_seconds 15 * 60

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, &reserve_handoff/1)
  end

  @doc false
  def give_up(%{data: %{occasion: :series} = post} = changeset, _context) do
    # A failed delivery rolls back the claim on the ordinary announcement.
    # Take the same lock and claim it again when recording the final outcome.
    lock_connection(post.social_connection_id)

    case resolve_announcement(post, load_huddl(post.huddl_id)) do
      {:ok, resolved} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:occasion, resolved.occasion)
        |> Ash.Changeset.force_change_attribute(:state, :not_sent)

      :already_planned ->
        Ash.Changeset.force_change_attribute(changeset, :state, :skipped)
    end
  end

  def give_up(changeset, _context),
    do: Ash.Changeset.force_change_attribute(changeset, :state, :not_sent)

  # Reserve before opening the delivery transaction. A rollback after the
  # webhook was accepted must not make the post eligible for a second send.
  defp reserve_handoff(changeset) do
    {:ok, reserved} =
      Repo.transact(fn ->
        lock_connection(changeset.data.social_connection_id)

        post =
          SocialPost
          |> Ash.Query.filter(
            id == ^changeset.data.id and state == :scheduled and due_at <= now()
          )
          |> Ash.Query.lock(:for_update)
          |> Ash.read_one!(authorize?: false)

        if post, do: Ash.update(post, %{}, action: :give_up, authorize?: false), else: {:ok, nil}
      end)

    case reserved do
      %{state: :not_sent} -> prepare_delivery(%{changeset | data: reserved})
      _ -> changeset
    end
  end

  defp prepare_delivery(changeset) do
    changeset
    |> Ash.Changeset.before_action(fn cs -> deliver_due(cs, cs.data, DateTime.utc_now()) end)
    |> Ash.Changeset.after_transaction(&retry_rejection/2)
  end

  # The platform explicitly rejected this request. Release the claim before
  # reporting failure to Oban so its ordinary backoff and attempt limit apply.
  defp retry_rejection(_changeset, {:ok, %{state: :scheduled}}),
    do: {:error, "The social platform temporarily refused delivery"}

  defp retry_rejection(_changeset, result), do: result

  defp deliver_due(changeset, post, now) do
    connection = lock_connection(post.social_connection_id)
    huddl = load_huddl(post.huddl_id)

    with true <- sendable?(post, connection, huddl, now),
         {:ok, post} <- resolve_announcement(post, huddl) do
      send_post(changeset, post, connection, huddl, now)
    else
      _skip ->
        Ash.Changeset.force_change_attribute(changeset, :state, :skipped)
    end
  end

  # Claim the ordinary announcement's unique slot before contacting the
  # provider. A concurrent schedule can therefore only conflict before send.
  defp resolve_announcement(%{occasion: :series} = post, %{huddl_template: nil}) do
    ordinary =
      Ash.Query.filter(
        SocialPost,
        social_connection_id == ^post.social_connection_id and huddl_id == ^post.huddl_id and
          occasion == :when_published
      )

    if Ash.exists?(ordinary, authorize?: false) do
      :already_planned
    else
      {:ok, Ash.update!(post, %{}, action: :announce_one_off, authorize?: false)}
    end
  end

  defp resolve_announcement(post, _huddl), do: {:ok, post}

  defp sendable?(post, connection, huddl, now) do
    connection.state == :posting and huddl != nil and
      DateTime.diff(now, post.due_at) <= @grace_seconds and
      huddl_sendable?(post.occasion, huddl, now)
  end

  defp huddl_sendable?(_occasion, %{is_private: true}, _now), do: false
  defp huddl_sendable?(_occasion, %{group: %{is_public: false}}, _now), do: false
  defp huddl_sendable?(:cancelled, huddl, _now), do: Huddl.cancelled?(huddl)
  defp huddl_sendable?(:moved, huddl, _now), do: Schedule.postable?(huddl)

  defp huddl_sendable?(_occasion, huddl, now),
    do: Schedule.postable?(huddl) and DateTime.after?(huddl.starts_at, now)

  defp send_post(changeset, post, connection, huddl, now) do
    {body, link} = parts(post, connection, huddl)

    case Social.post(connection, body, link) do
      :ok ->
        changeset
        |> Ash.Changeset.force_change_attribute(:state, :sent)
        |> Ash.Changeset.force_change_attribute(:sent_at, now)

      {:error, :revoked} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:state, :not_sent)
        |> Ash.Changeset.after_action(fn _changeset, post ->
          :ok = stop(connection, huddl)
          {:ok, post}
        end)

      {:error, %Req.TransportError{reason: reason}} when reason in [:econnrefused, :nxdomain] ->
        Ash.Changeset.force_change_attribute(changeset, :state, :scheduled)

      # A gateway can lose an upstream response after the platform accepted the post.
      {:error, {:status, status}} when status in 400..599 and status not in [502, 504] ->
        Ash.Changeset.force_change_attribute(changeset, :state, :scheduled)

      {:error, _unknown_outcome} ->
        Ash.Changeset.force_change_attribute(changeset, :state, :not_sent)
    end
  end

  # The connection stops posting and its owner hears about it, once: only
  # a connection that was posting is moved, so later refusals stay quiet.
  defp stop(connection, huddl) do
    stopped =
      Communities.mark_social_connection_needs_reconnecting!(connection, authorize?: false)

    if connection.state == :posting and stopped.state == :needs_reconnecting do
      owner = Ash.get!(Huddlz.Accounts.User, huddl.group.owner_id, authorize?: false)

      {:ok, _job} =
        Notifications.deliver(owner, :social_connection_stopped, %{
          "group_name" => to_string(huddl.group.name),
          "group_slug" => to_string(huddl.group.slug),
          "channel_name" => connection.channel_name,
          "platform" => Kind.label(connection.kind),
          "huddl_id" => huddl.id,
          "huddl_title" => huddl.title
        })
    end

    :ok
  end

  defp parts(post, connection, huddl) do
    Post.parts(huddl,
      moment: post.occasion,
      opening_line: connection.opening_line,
      link: Social.huddl_link(huddl),
      series: huddl.huddl_template,
      previous_starts_at: post.previous_starts_at,
      previous_time_zone: post.previous_time_zone
    )
  end

  # Posts through one connection go one at a time, so a refusal is seen by
  # the next post and the owner is emailed once.
  defp lock_connection(id) do
    SocialConnection
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(authorize?: false)
  end

  defp load_huddl(id) do
    Huddl
    |> Ash.Query.for_read(:get_for_mutation, %{id: id})
    |> Ash.Query.load([:group, :huddl_template, :rsvp_count, :waitlist_count])
    |> Ash.read_one!(authorize?: false)
  end
end
