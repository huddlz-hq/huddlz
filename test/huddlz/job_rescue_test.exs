defmodule Huddlz.JobRescueTest do
  use Huddlz.DataCase, async: false

  alias Huddlz.Accounts.EmailChangeDelivery
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation.EmailWorker
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker

  defmodule UnavailableMailer do
    use Swoosh.Adapter

    def deliver(_email, config), do: {:error, Keyword.fetch!(config, :reason)}
  end

  for reason <- [
        %Req.TransportError{reason: :closed},
        %Req.TransportError{reason: :timeout},
        %Req.TransportError{reason: {:tls_alert, {:unknown_ca, ~c"unknown CA"}}},
        %Req.TransportError{reason: :econnrefused},
        %Req.TransportError{reason: :nxdomain},
        {503, "unavailable"}
      ] do
    test "approval mail retries after #{inspect(reason)}" do
      original = Application.fetch_env!(:huddlz, Huddlz.Mailer)
      on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, original) end)
      reason = unquote(Macro.escape(reason))
      Application.put_env(:huddlz, Huddlz.Mailer, adapter: UnavailableMailer, reason: reason)

      job = approval_job("approval@example.com")
      assert %{failure: 1} = Oban.drain_queue(queue: :notifications)
      assert Repo.reload!(job).state == "retryable"

      Application.put_env(:huddlz, Huddlz.Mailer, original)
      assert %{success: 1} = Oban.drain_queue(queue: :notifications, with_scheduled: true)
      assert_received {:email, %{to: [{"", "approval@example.com"}]}}
    end
  end

  test "the configured lifeline rescues only overdue attempts and the rescued job completes once" do
    plugins =
      :huddlz
      |> Application.fetch_env!(:ash_domains)
      |> AshOban.config(Keyword.delete(Application.fetch_env!(:huddlz, Oban), :testing))
      |> Oban.Config.new()
      |> Map.fetch!(:plugins)

    opts = Keyword.take(plugins, [Oban.Lifeline])

    start_supervised!(
      {Oban,
       name: __MODULE__,
       repo: Repo,
       peer: Oban.Peers.Isolated,
       notifier: Oban.Notifiers.Isolated,
       queues: [],
       plugins: opts}
    )

    stale = approval_job("old@example.com")
    recent = approval_job("new@example.com")
    now = DateTime.utc_now()

    for {job, attempted_at} <- [{stale, DateTime.add(now, -1, :day)}, {recent, now}] do
      Repo.update_all(from(j in Oban.Job, where: j.id == ^job.id),
        set: [state: "executing", attempt: 1, attempted_at: attempted_at]
      )
    end

    lifeline = Oban.Registry.whereis(__MODULE__, {:plugin, Oban.Lifeline})
    assert is_pid(lifeline)
    send(lifeline, :rescue)
    :sys.get_state(lifeline)

    assert Repo.reload!(recent).state == "executing"
    assert Repo.reload!(stale).state == "available"
    assert %{success: 1} = Oban.drain_queue(queue: :notifications)
    assert Repo.reload!(stale).state == "completed"
    assert_received {:email, %{to: [{"", "old@example.com"}]}}
    refute_received {:email, _}
  end

  for handoff <- [nil, "ready", "started", "sent"] do
    @tag handoff: handoff
    test "rescued approval, invitation and notification mail with handoff #{inspect(handoff)}", %{
      handoff: handoff
    } do
      owner = generate(user(confirmed_at: DateTime.utc_now()))
      group = generate(group(is_public: false, owner_id: owner.id, actor: owner))

      invitation =
        Communities.invite_to_group_by_email!(group.id, "invitee@example.com", :member,
          actor: owner
        )

      invite_job =
        from(j in Oban.Job, where: j.args["invitation_id"] == ^invitation.id) |> Repo.one!()

      {:ok, notice_job} = Notifications.deliver(owner, :password_changed)

      for {worker, job, subject} <- [
            {EmailChangeDelivery, approval_job("old@example.com"),
             "Approve your huddlz email change"},
            {EmailWorker, invite_job, "Invitation to #{group.name}"},
            {DeliverWorker, notice_job, "Your huddlz password was changed"}
          ] do
        meta = if handoff, do: %{"mail_handoff" => handoff}, else: %{}
        rescued = Repo.update!(Ecto.Changeset.change(job, meta: meta, attempt: 2))

        assert :ok = worker.perform(Repo.reload!(rescued))

        if handoff == "sent" do
          refute_received {:email, %{subject: ^subject}}
        else
          assert_received {:email, %{subject: ^subject}}
        end

        assert :ok = worker.perform(Repo.reload!(job))
        refute_received {:email, %{subject: ^subject}}
      end
    end
  end

  test "long-running workers finish before the rescue threshold" do
    rescue_after =
      Application.fetch_env!(:huddlz, Oban)[:lifeline][:rescue_after]
      |> Oban.Period.to_milliseconds()

    for worker <- [
          Huddlz.Sitemaps.Refresh,
          Communities.Workers.RegenerateRecurringSeries,
          Communities.Group.SlugRepair
        ] do
      timeout = worker.timeout(%Oban.Job{})
      assert is_integer(timeout) and timeout < rescue_after
    end
  end

  test "cleanup jobs enqueued directly retain a rescue attempt" do
    for resource <- [
          Huddlz.Accounts.ProfilePicture,
          Communities.GroupImage,
          Communities.HuddlCoverImage
        ] do
      trigger = AshOban.Info.oban_trigger(resource, :cleanup_storage)
      assert trigger.worker.new(%{}).changes.max_attempts >= 2
    end
  end

  defp approval_job(address) do
    EmailChangeDelivery.new(%{
      to: address,
      old_email: address,
      new_email: "other@example.com",
      token: "test-token"
    })
    |> Oban.insert!()
  end
end
