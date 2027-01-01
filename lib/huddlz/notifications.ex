defmodule Huddlz.Notifications do
  @moduledoc """
  Notifications domain — email and push orchestrator, and in-app feed.

  Public entry point for raising a notification. `deliver/3` persists an
  in-app `Notification` row (synchronous), enqueues an Oban job that
  resolves the user's email preferences and dispatches to the right sender,
  and enqueues another that finds the phones they have notifications on for.

      Huddlz.Notifications.deliver(user, :password_changed, %{...})
      #=> {:ok, %Oban.Job{}}

  Email preferences gate email delivery only, and push preferences gate pushes
  only — every triggered notification is recorded in the in-app feed
  regardless of pref state.

  A notification about a huddl reaches only a person who can open that huddl:
  `deliver/3` checks before anything is recorded or queued, and the queued
  email or push is checked again when it is sent. Fan-out checks the batch together,
  so callers resolve who signed up and leave who can still see it to this
  module. See `Huddlz.Notifications.HuddlAccess`.

  See `docs/notifications.md` for the system spec and `Huddlz.Notifications.Triggers`
  for the registry of trigger codes.
  """

  use Ash.Domain, otp_app: :huddlz, extensions: [AshJsonApi.Domain]

  resources do
    resource Huddlz.Notifications.Notification do
      define :create_notification, action: :create
      define :get_notification, action: :get_for_user, get_by: [:id]
      define :list_for_user, action: :for_user
      define :mark_read, action: :mark_read
      define :mark_unread, action: :mark_unread
    end

    resource Huddlz.Notifications.PushDevice do
      define :register_push_device, action: :register
      define :unregister_push_device, action: :unregister
    end

    resource Huddlz.Notifications.PushSettings do
      define :get_push_settings, action: :get
      define :update_push_settings, action: :update, args: [:preferences]
    end
  end

  require Ash.Query
  require Logger

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications.Apns
  alias Huddlz.Notifications.Attribution
  alias Huddlz.Notifications.HuddlAccess
  alias Huddlz.Notifications.JobMail
  alias Huddlz.Notifications.Notification
  alias Huddlz.Notifications.Push
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.PushFanOutWorker
  alias Huddlz.Notifications.SeriesReference
  alias Huddlz.Notifications.Summary
  alias Huddlz.Notifications.Triggers
  alias Huddlz.Notifications.UpdateReference
  alias HuddlzWeb.Endpoint

  # The trigger registry references sender modules for phases that haven't
  # shipped yet (e.g. the deferred digests). Those modules don't exist on
  # disk, and `deliver_now/2` guards the dynamic dispatch with
  # `ensure_sender_implemented!/2`. Tell the compiler not to flag the
  # not-yet-defined `build/2` calls — the runtime guard is the contract. An
  # `:inbox` trigger has no sender at all.
  @compile {:no_warn_undefined,
            [
              {nil, :build, 2},
              {Huddlz.Notifications.Senders.WeeklyDigest, :build, 2},
              {Huddlz.Notifications.Senders.ReactivationNudge, :build, 2}
            ]}

  @unsubscribe_salt "notifications:unsubscribe"
  @pubsub Huddlz.PubSub
  @topic_prefix "notifications:unread:"
  # 30 days — long enough for an email to sit in an inbox over a vacation.
  @unsubscribe_max_age 60 * 60 * 24 * 30
  # Update notifications describe current state, so identical rapid retries
  # should share both the email job and the canonical in-app row. So do the
  # spots someone loses across a series that closes to them all at once.
  @deduplicated_in_app_triggers [:huddl_updated, :huddl_series_updated, :spot_released]

  @type deliver_result :: :sent | :skipped | {:error, term()} | {:cancel, term()}

  @doc """
  Enqueue an Oban job that will deliver the email asynchronously.

  Returns `{:ok, %Oban.Job{}}` when the job is inserted, `{:error, reason}`
  if Oban refuses it. The trigger is validated up front so callers find out
  about typos at enqueue time rather than after a job is already scheduled,
  and so is a payload that carries a huddl's details without its `"huddl_id"`.

  Use this for an individual recipient and `deliver_many/3` for fan-out. It avoids holding
  request handlers open while SMTP completes and lets failed deliveries
  retry on the worker's backoff schedule.
  """
  @spec deliver(User.t(), atom(), map()) ::
          {:ok, Oban.Job.t() | :skipped} | {:error, term()}
  def deliver(%User{} = user, trigger, payload \\ %{}) when is_atom(trigger) do
    with {:skipped, _reason} <- deliver_or_reason(user, trigger, payload) do
      {:ok, :skipped}
    end
  end

  @doc """
  `deliver/3` for a caller inside a transaction that must not commit unless
  the person was told.

  The inbox row is written and, unless `email?: false`, the email and any
  pushes are queued; if any of it fails, an error is returned for the caller to
  roll back with, so the caller's change and the notification stand or fall
  together.
  """
  @spec deliver_in_transaction(User.t(), atom(), map(), keyword()) :: :ok | {:error, term()}
  def deliver_in_transaction(%User{id: user_id} = user, trigger, payload, opts \\ [])
      when is_atom(trigger) do
    payload = stored_payload!(trigger, payload)

    if reachable?(user, trigger) and HuddlAccess.readable?(payload, user) do
      with {:ok, _notification} <- create_in_app_notification(user_id, trigger, payload) do
        queue_messages(user_id, trigger, payload, Keyword.get(opts, :email?, true))
      end
    else
      :ok
    end
  end

  defp queue_messages(_user_id, _trigger, _payload, false), do: :ok

  defp queue_messages(user_id, trigger, payload, true) do
    with {:ok, _job} <- queue(user_id, trigger, payload),
         do: PushFanOutWorker.enqueue([{user_id, payload}], trigger)
  end

  @doc """
  `deliver/3`, saying why nothing was raised: `:unreachable` when the account
  takes no notifications of this kind, `:unreadable` when it cannot open a
  huddl the payload names. For callers that hold something on the delivery's
  behalf and must know whether to keep it.
  """
  @spec deliver_or_reason(User.t(), atom(), map()) ::
          {:ok, Oban.Job.t()} | {:skipped, :unreachable | :unreadable} | {:error, term()}
  def deliver_or_reason(%User{id: user_id} = user, trigger, payload \\ %{})
      when is_atom(trigger) do
    payload = stored_payload!(trigger, payload)

    cond do
      not reachable?(user, trigger) -> {:skipped, :unreachable}
      not HuddlAccess.readable?(payload, user) -> {:skipped, :unreadable}
      true -> enqueue_all(user_id, trigger, payload)
    end
  end

  defp enqueue_all(user_id, trigger, payload) do
    result = enqueue(user_id, trigger, payload)
    queue_pushes([{user_id, payload}], trigger)
    result
  end

  @doc "Raises a shared notification for each eligible recipient, stopping on enqueue failure."
  def deliver_many([], _trigger, _payload), do: :ok

  def deliver_many(user_ids, trigger, payload) do
    payload = stored_payload!(trigger, payload)
    deliveries = user_ids |> Map.new(&{&1, payload}) |> eligible_deliveries(trigger)

    with :ok <- enqueue_each(deliveries, trigger), do: queue_pushes(deliveries, trigger)
  end

  defp enqueue_each(deliveries, trigger) do
    Enum.reduce_while(deliveries, :ok, fn {id, payload}, :ok ->
      case enqueue(id, trigger, payload) do
        {:ok, _job} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  @doc """
  Raises an `:inbox` notification for each eligible recipient. When it's about a
  huddl, someone who has an unread one about it already gets no second one. It's
  never emailed or pushed.
  """
  @spec deliver_to_inbox([Ecto.UUID.t()], atom(), map()) :: :ok
  def deliver_to_inbox(user_ids, trigger, payload) do
    payload = stored_payload!(trigger, payload)

    (user_ids -- already_told(user_ids, trigger, payload))
    |> Map.new(&{&1, payload})
    |> eligible_deliveries(trigger)
    |> Enum.each(fn {id, payload} -> persist_in_app_notification(id, trigger, payload) end)
  end

  defp already_told(user_ids, trigger, %{"huddl_id" => huddl_id}) do
    trigger
    |> unread_about(huddl_id)
    |> Ash.Query.filter(user_id in ^user_ids)
    |> Ash.Query.select([:user_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.user_id)
  end

  defp already_told(_user_ids, _trigger, _payload), do: []

  defp unread_about(trigger, huddl_id) do
    Ash.Query.filter(
      Notification,
      trigger == ^to_string(trigger) and is_nil(read_at) and
        fragment("? ->> 'huddl_id'", payload) == ^huddl_id
    )
  end

  @doc "Raises each person's series summary. An enqueue failure does not stop the remaining summaries."
  def deliver_series_summaries(payloads_by_user) do
    trigger = :huddl_series_updated

    deliveries =
      payloads_by_user
      |> Map.new(fn {id, payload} -> {id, stored_payload!(trigger, payload)} end)
      |> eligible_deliveries(trigger)

    Enum.each(deliveries, fn {id, payload} -> enqueue(id, trigger, payload) end)
    queue_pushes(deliveries, trigger)
  end

  defp eligible_deliveries(payloads, _trigger) when map_size(payloads) == 0, do: []

  defp eligible_deliveries(payloads, trigger) do
    User
    |> Ash.Query.filter(id in ^Map.keys(payloads))
    |> Ash.Query.select([:id, :deleted_at, :suspended_at])
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&reachable?(&1, trigger))
    |> Enum.map(&{&1.id, Map.fetch!(payloads, &1.id)})
    |> HuddlAccess.readable_deliveries()
  end

  defp stored_payload!(trigger, payload) do
    _ = Triggers.fetch!(trigger)
    # The payload is checked in the shape it is stored and sent in: string
    # keys all the way down, whatever the caller built it with.
    payload = payload |> Jason.encode!() |> Jason.decode!()
    :ok = HuddlAccess.require_huddl_id!(payload, trigger)
    Map.delete(payload, "virtual_link")
  end

  defp enqueue(user_id, trigger, payload) do
    case queue(user_id, trigger, payload) do
      {:ok, %Oban.Job{conflict?: true} = job}
      when trigger in @deduplicated_in_app_triggers ->
        {:ok, job}

      {:ok, job} ->
        persist_in_app_notification(user_id, trigger, payload)
        {:ok, job}

      {:error, reason} = err ->
        persist_in_app_notification(user_id, trigger, payload)

        Logger.warning(
          "Failed to enqueue #{inspect(trigger)} notification for user #{user_id}: #{inspect(reason)}"
        )

        err
    end
  end

  # A push is a courtesy on top of the inbox and the email, so failing to queue
  # one is logged and nothing else waits on it.
  defp queue_pushes(deliveries, trigger) do
    with {:error, reason} <- PushFanOutWorker.enqueue(deliveries, trigger) do
      Logger.warning("Failed to enqueue #{inspect(trigger)} pushes: #{inspect(reason)}")
    end

    :ok
  end

  defp queue(user_id, trigger, payload) do
    Application.fetch_env!(:huddlz, :notification_queue).enqueue(%{
      user_id: user_id,
      trigger: Triggers.preference_key(trigger),
      payload: payload
    })
  end

  # In-app feed persistence runs alongside the email enqueue. A failure here
  # logs but does not block the email path — the two channels are decoupled.
  defp persist_in_app_notification(user_id, trigger, payload) do
    case create_in_app_notification(user_id, trigger, payload) do
      {:ok, _notification} ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Failed to persist #{inspect(trigger)} notification for user #{user_id}: #{inspect(reason)}"
        )

        :error
    end
  end

  defp create_in_app_notification(user_id, trigger, payload) do
    summary = Summary.summarize(trigger, payload)
    if is_tuple(trigger), do: mark_earlier_reminders_read(user_id, payload["huddl_id"])

    Notification
    |> Ash.Changeset.for_create(
      :create,
      %{
        user_id: user_id,
        trigger: Triggers.preference_key(trigger),
        payload: payload,
        title: summary.title,
        description: summary.description,
        source_url: summary.source_url,
        # Someone who just RSVPd knows.
        read_at: if(trigger == :rsvp_confirmation, do: DateTime.utc_now())
      },
      authorize?: false
    )
    |> Ash.create()
  end

  # The newest reminder about a huddl says it all.
  defp mark_earlier_reminders_read(user_id, huddl_id) do
    Notification
    |> Ash.Query.filter(
      user_id == ^user_id and is_nil(read_at) and
        fragment("? ->> 'huddl_id'", payload) == ^huddl_id and
        fragment("? ~ '^huddl_(reminder|coming_up)_'", trigger)
    )
    |> Ash.bulk_update!(:mark_all_read, %{}, authorize?: false)
  end

  @doc false
  # Synchronous delivery. Internal to the notifications pipeline — only
  # `Huddlz.Notifications.DeliverWorker` should call this. App code uses
  # `deliver/3` so that delivery happens off the request path with retry.
  @spec deliver_now(User.t(), atom(), map()) :: deliver_result()
  def deliver_now(user, trigger, payload \\ %{}, job \\ nil) do
    wanted? = &should_deliver?(user, &1, Triggers.fetch!(&1))

    with {:ok, actual, payload} <- current_message(user, trigger, payload, wanted?) do
      entry = Triggers.fetch!(actual)
      ensure_sender_implemented!(actual, entry.sender)

      case JobMail.deliver(entry.sender.build(user, sent_as(actual, payload)), job) do
        {:ok, _result} -> :sent
        other -> other
      end
    end
  end

  # The link that stops a message people chose a time for names that time.
  defp sent_as({_trigger, minutes}, payload), do: Map.put(payload, "minutes_before", minutes)
  defp sent_as(_trigger, payload), do: payload

  @doc false
  # What a queued push says by the time it is sent, if this person should still
  # get it. For `Huddlz.Notifications.PushWorker`.
  @spec push_message(User.t(), atom(), map()) :: {:ok, map()} | :skipped
  def push_message(user, trigger, payload) do
    wanted? = &push_preference_for(user, &1)

    with {:ok, actual, payload} <- current_message(user, trigger, payload, wanted?) do
      {:ok, Push.Message.build(actual, payload)}
    end
  end

  # What a queued message has become by the time it is sent, if this person
  # should still get it.
  defp current_message(user, trigger, payload, wanted?) do
    # Check every huddl named when the message was queued, including dates that
    # series resolution may remove from its calendar. A cancellation goes out
    # even if the huddl has closed to them since: they had a spot, and it says
    # nothing they couldn't read then.
    with true <- reachable?(user, trigger),
         true <- trigger == :huddl_cancelled or HuddlAccess.readable?(payload, user),
         [{_, _} = message] <- SeriesReference.resolve_many([{trigger, payload}], user),
         [{actual, payload}] <- UpdateReference.resolve_many([message], user),
         true <- wanted?.(actual),
         true <- still_relevant?(user, actual, payload) do
      {:ok, actual, Attribution.resolve(payload, user)}
    else
      _ -> :skipped
    end
  end

  # Queued suggestions can also outlive membership or reminder changes, and a
  # delivery held up for long enough is about a huddl too old to mention.
  defp still_relevant?(user, :group_join_suggestion, %{
         "group_id" => group_id,
         "huddl_id" => huddl_id
       }) do
    join_suggestion_timely?(huddl_id) and Huddlz.Communities.drop_in?(group_id, actor: user)
  end

  defp still_relevant?(_user, :group_join_suggestion, _payload), do: false

  # A retry can come after the huddl was called off or moved, which raises a
  # notification of its own, or after the person gave up their spot.
  defp still_relevant?(user, {trigger, _minutes}, payload) do
    %{"huddl_id" => huddl_id, "starts_at_iso" => iso} = payload
    {:ok, starts_at, _offset} = DateTime.from_iso8601(iso)
    going? = trigger == :huddl_reminder

    not is_nil(
      Huddlz.Communities.get_huddl_still_worth_reminding!(huddl_id, user.id, starts_at, going?,
        authorize?: false
      )
    )
  end

  # News of a huddl that is off or over is no use, and would come after the
  # word that it was cancelled.
  defp still_relevant?(_user, trigger, %{"huddl_id" => huddl_id})
       when trigger in [:huddl_new, :huddl_updated],
       do: still_on?(huddl_id)

  # Nor is word of a spot the person has given up since.
  defp still_relevant?(user, trigger, %{"huddl_id" => huddl_id})
       when trigger in [:rsvp_confirmation, :waitlist_promoted],
       do: still_on?(huddl_id, %{attendee_id: user.id})

  defp still_relevant?(_user, _trigger, _payload), do: true

  defp still_on?(huddl_id, params \\ %{}) do
    not is_nil(Huddlz.Communities.get_huddl_still_on!(huddl_id, params, authorize?: false))
  end

  # Raises when the lookup itself fails, so the delivery is retried instead
  # of being counted as skipped: the person's one suggestion is already claimed.
  defp join_suggestion_timely?(huddl_id) do
    not is_nil(
      Huddlz.Communities.get_huddl_timely_for_join_suggestion!(huddl_id, authorize?: false)
    )
  end

  # The registry references sender modules for triggers whose phases haven't
  # shipped yet. Raise a clear error rather than the cryptic
  # UndefinedFunctionError you'd get from a missing module/function.
  defp ensure_sender_implemented!(trigger, sender) do
    Code.ensure_loaded(sender)

    unless function_exported?(sender, :build, 2) do
      raise ArgumentError,
            "Notification sender #{inspect(sender)} for trigger #{inspect(trigger)} " <>
              "is not yet implemented. Implement Huddlz.Notifications.Sender.build/2 in that module."
    end
  end

  @doc """
  Mark every unread notification owned by `user` as read in a single SQL
  UPDATE.

  Replaces N round-trips of `mark_read/1` for the case where the actor wants
  to clear their inbox in one click. The update policy on `Notification`
  scopes the bulk to the actor's own rows; the query filter narrows to
  `is_nil(read_at)` so reads aren't re-stamped.

  Returns `:ok` on success, `{:error, term()}` if Ash reports any failures.
  """
  @spec mark_all_read(User.t()) :: :ok | {:error, term()}
  def mark_all_read(%User{} = user),
    do: mark_read_in_bulk(Ash.Query.filter(Notification, is_nil(read_at)), user)

  @doc "Marks what `trigger` has told `user` about a huddl as read, since they've seen it."
  @spec mark_seen(User.t(), atom(), Ecto.UUID.t()) :: :ok | {:error, term()}
  def mark_seen(%User{} = user, trigger, huddl_id) do
    unread = unread_about(trigger, huddl_id)
    if Ash.exists?(unread, actor: user), do: mark_read_in_bulk(unread, user), else: :ok
  end

  defp mark_read_in_bulk(query, user) do
    query
    |> Ash.bulk_update(:mark_all_read, %{},
      actor: user,
      return_records?: false,
      return_errors?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} ->
        Phoenix.PubSub.broadcast(@pubsub, unread_topic(user.id), unread_changed(user.id))
        :ok

      %Ash.BulkResult{errors: errors} ->
        {:error, errors}
    end
  end

  @doc """
  Return the actor's unread in-app notification count.
  """
  @spec unread_count(User.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def unread_count(%User{} = user) do
    Notification
    |> Ash.Query.for_read(:for_user, %{}, actor: user)
    |> Ash.Query.filter(is_nil(read_at))
    |> Ash.count()
  end

  @doc """
  Subscribe the current process to unread-count changes for one person.
  """
  @spec subscribe_to_unread_count(User.t()) :: :ok | {:error, term()}
  def subscribe_to_unread_count(%User{id: user_id}) do
    Phoenix.PubSub.subscribe(@pubsub, unread_topic(user_id))
  end

  @doc "What a person's open pages hear when their unread count may have changed."
  def unread_changed(user_id), do: {:notification_unread_count_changed, user_id}

  defp unread_topic(user_id), do: @topic_prefix <> to_string(user_id)

  @doc """
  Pure decision function: should this email be sent?

  Used by `deliver_now/3` and useful directly in tests for asserting the
  preference matrix without going through the mailer.
  """
  @spec should_deliver?(User.t(), atom(), map()) :: boolean()
  def should_deliver?(user, trigger, entry) do
    reachable?(user, trigger) and user_can_receive?(user, entry.category) and
      preference_allows?(user, trigger, entry)
  end

  # A deleted account hears nothing at all. A suspended account hears from
  # huddlz exactly once, about the suspension itself. Nothing else reaches
  # it, in-app or by email.
  defp reachable?(%User{deleted_at: %DateTime{}}, _trigger), do: false

  defp reachable?(%User{suspended_at: %DateTime{}}, trigger),
    do: trigger == :account_suspended

  defp reachable?(_user, _trigger), do: true

  # Transactional security emails (password changed, account removed, etc.)
  # must go through even before email confirmation — otherwise an attacker
  # could mutate accounts in the unconfirmed window with no notice. Activity
  # and digest emails wait until the user has confirmed their address.
  defp user_can_receive?(%User{}, :transactional), do: true
  defp user_can_receive?(%User{confirmed_at: nil}, _category), do: false
  defp user_can_receive?(%User{}, _category), do: true
  defp user_can_receive?(_, _), do: false

  defp preference_allows?(_user, _trigger, %{category: :transactional}), do: true
  defp preference_allows?(user, trigger, _entry), do: preference_for(user, trigger)

  @doc """
  Resolved boolean preference for `user` + `trigger`. Falls back to the
  registry default if no explicit preference is set.
  """
  @spec preference_for(User.t(), Triggers.t()) :: boolean()
  def preference_for(user, trigger) do
    entry = Triggers.fetch!(trigger)
    key = Triggers.preference_key(trigger)

    case Map.get(user.notification_preferences || %{}, key) do
      value when is_boolean(value) -> value
      _ -> entry.default
    end
  end

  @doc """
  Whether `trigger` should reach this person's phones. Falls back to where the
  registry starts it, and an essential one is always sent. Unlike activity
  email it does not wait for a confirmed address: the phone is signed in.
  """
  @spec push_preference_for(User.t(), Triggers.t()) :: boolean()
  def push_preference_for(user, trigger) do
    case Triggers.push(trigger) do
      :always -> true
      :never -> false
      default -> Map.get(user.push_preferences, Triggers.preference_key(trigger), default == :on)
    end
  end

  @doc "Whether this server can send pushes at all."
  @spec push_configured?() :: boolean()
  defdelegate push_configured?, to: Apns, as: :configured?

  @doc "Stop pushes to every phone a person has."
  @spec forget_push_devices(Ecto.UUID.t()) :: :ok
  def forget_push_devices(user_id) do
    PushDevice |> Ash.Query.filter(user_id == ^user_id) |> forget()
  end

  @doc """
  Stop pushes to a phone the app is gone from. One that registered again after
  `since`, when its push service last saw it gone, is kept.
  """
  @spec forget_push_device(PushDevice.t(), DateTime.t() | nil) :: :ok
  def forget_push_device(%PushDevice{id: id, registered_at: seen_at}, since) do
    gone_since = since || seen_at

    PushDevice |> Ash.Query.filter(id == ^id and registered_at <= ^gone_since) |> forget()
  end

  defp forget(query) do
    Ash.bulk_destroy!(query, :unregister, %{}, authorize?: false)
    :ok
  end

  @doc """
  Build a signed token for the unsubscribe confirmation flow. Token is bound
  to the user id and trigger so it cannot be reused for another user or
  another category.
  """
  @spec unsubscribe_token(User.t(), Triggers.t()) :: String.t()
  def unsubscribe_token(%User{id: user_id}, trigger) do
    Phoenix.Token.sign(Endpoint, @unsubscribe_salt, {user_id, Triggers.preference_key(trigger)})
  end

  @doc """
  Verify an unsubscribe token. Returns `{:ok, {user_id, trigger}}` if the
  token is valid and not expired. Otherwise `{:error, reason}`.
  """
  @spec verify_unsubscribe_token(String.t()) ::
          {:ok, {Ecto.UUID.t(), Triggers.t()}} | {:error, atom()}
  def verify_unsubscribe_token(token) when is_binary(token) do
    with {:ok, {user_id, name}} <-
           Phoenix.Token.verify(Endpoint, @unsubscribe_salt, token, max_age: @unsubscribe_max_age),
         # Links sent before January 2027 carry the name as an atom.
         {:ok, trigger} <- Triggers.from_key(to_string(name)) do
      {:ok, {user_id, trigger}}
    else
      {:error, reason} -> {:error, reason}
      :error -> {:error, :invalid}
    end
  end
end
