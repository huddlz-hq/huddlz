defmodule Huddlz.JobRescueTest do
  use Huddlz.DataCase, async: false

  alias Huddlz.Accounts.EmailChangeDelivery
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation.EmailWorker
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker
  alias Huddlz.Notifications.JobMail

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
    :ok = JobMail.prepare(Repo.reload!(stale))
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

  test "replaying each kind of mail job hands its message to the provider once" do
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
      assert :ok = worker.perform(Repo.reload!(job))
      assert_received {:email, %{subject: ^subject}}
      assert :ok = worker.perform(Repo.reload!(job))
      refute_received {:email, %{subject: ^subject}}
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

  test "an interrupted mail handoff is visible and the provider is not called again" do
    job = approval_job("old@example.com") |> Repo.reload!()
    # This is the committed state between starting the provider request and
    # receiving its acknowledgement.
    Repo.update!(Ecto.Changeset.change(job, meta: %{"mail_handoff" => "started"}))
    assert {:cancel, :mail_delivery_unconfirmed} = EmailChangeDelivery.perform(job)
    refute_received {:email, _}
  end

  test "an older interrupted mail job with no handoff record is not sent again" do
    job = approval_job("legacy@example.com") |> Repo.reload!()
    interrupted = %{job | attempt: 2, errors: []}
    assert {:cancel, :mail_delivery_unconfirmed} = EmailChangeDelivery.perform(interrupted)
    refute_received {:email, _}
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
