defmodule Huddlz.Communities.InvitationRolloutTest do
  use Huddlz.DataCase, async: false

  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation.{ConfirmedRecipientWorker, EmailWorker}
  alias Huddlz.Notifications

  @version 20_261_130_032_910
  @migration Huddlz.Repo.Migrations.RecordInvitationAnnouncement

  setup_all do
    unless Code.ensure_loaded?(@migration),
      do: Code.require_file("priv/repo/migrations/#{@version}_record_invitation_announcement.exs")

    :ok
  end

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))
    migrate(:down)
    %{owner: owner, group: group}
  end

  test "backfill can run up/up/down/up and leaves a missed announcement for confirmation", ctx do
    told = generate(user())
    waiting = generate(user(confirmed_at: nil))
    announced = legacy_bind(ctx, told)
    missed = legacy_bind(ctx, waiting)
    legacy_announce(ctx, announced, told)
    assert_email(told)
    migrate(:up)
    refute invitation(missed).announced_at
    for direction <- [:up, :down, :up], do: migrate(direction)
    assert invitation(announced).announced_at
    refute invitation(missed).announced_at
    assert [] == Communities.group_invitations_for_actor!(actor: waiting)

    confirmed = confirm(waiting)
    replay(missed, confirmed)
    assert_one_notice(missed, confirmed)
    assert_email(confirmed)
    replay(announced, told)
    assert_one_notice(announced, told)
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _}}
  end

  test "previous-release writers after migration and new workers tell the recipient once", ctx do
    migrate(:up)
    recipient = generate(user())
    id = legacy_bind(ctx, recipient)
    legacy_announce(ctx, id, recipient)
    assert_email(recipient)

    # A completed job may already have been pruned when confirmation runs again.
    Repo.query!("DELETE FROM oban_jobs WHERE args->'payload'->>'invitation_id' = $1", [id])
    refute invitation(id).announced_at
    replay(id, confirm(recipient))
    assert_one_notice(id, recipient)
    assert invitation(id).announced_at
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _}}
  end

  # Previous-release :invite writes a bound invitation, then NotifyInvitee
  # calls deliver/3 after commit. Keep the steps separate so the first test
  # can stop at the point where that callback could have been lost.
  defp legacy_bind(ctx, recipient) do
    id = Ecto.UUID.generate()

    Repo.query!(
      """
      INSERT INTO group_invitations (id, group_id, inviter_id, invitee_id, email, role, status, expires_at)
      VALUES ($1, $2, $3, $4, $5, 'member', 'pending', now() + interval '7 days')
      """,
      [
        uuid(id),
        uuid(ctx.group.id),
        uuid(ctx.owner.id),
        uuid(recipient.id),
        to_string(recipient.email)
      ]
    )

    id
  end

  defp legacy_announce(ctx, id, recipient) do
    payload = %{
      "invitation_id" => id,
      "group_name" => to_string(ctx.group.name),
      "inviter_id" => ctx.owner.id,
      "inviter_name" => ctx.owner.display_name,
      "role" => "member"
    }

    assert {:ok, job} =
             Notifications.ObanQueue.enqueue(%{
               user_id: recipient.id,
               trigger: "group_invitation",
               payload: payload
             })

    summary = Notifications.Summary.summarize(:group_invitation, payload)

    Repo.query!(
      """
      INSERT INTO notifications (user_id, trigger, payload, title, description, source_url)
      VALUES ($1, 'group_invitation', $2, $3, $4, $5)
      """,
      [uuid(recipient.id), payload, summary.title, summary.description, summary.source_url]
    )

    # Other workers use the current schema. Run just the old writer's email
    # job while this transaction still has the previous release's columns.
    Repo.query!("UPDATE oban_jobs SET queue = 'legacy_invites' WHERE id = $1", [job.id])

    assert %{success: 1, failure: 0} =
             Oban.drain_queue(queue: :legacy_invites, with_safety: false)
  end

  defp confirm(user) do
    {:ok, token, _} =
      AshAuthentication.Jwt.token_for_user(user, %{"act" => "reset_password_with_token"},
        domain: Huddlz.Accounts
      )

    user
    |> Ash.Changeset.for_update(:reset_password_with_token, %{
      reset_token: token,
      password: "ChangedPassword123!",
      password_confirmation: "ChangedPassword123!"
    })
    |> Ash.update!(authorize?: false)
  end

  defp replay(id, user) do
    drain()
    assert :ok = EmailWorker.perform(%Oban.Job{args: %{"invitation_id" => id}})

    assert :ok =
             ConfirmedRecipientWorker.perform(%Oban.Job{
               args: %{"user_id" => user.id, "email" => to_string(user.email)}
             })

    drain()
  end

  defp assert_one_notice(id, user) do
    assert [%{id: ^id}] = Communities.group_invitations_for_actor!(actor: user)
    notices = Notifications.list_for_user!(actor: user)

    assert [%{payload: %{"invitation_id" => ^id}}] =
             Enum.filter(notices, &(&1.trigger == "group_invitation"))
  end

  defp assert_email(user) do
    address = to_string(user.email)
    assert_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
  end

  defp drain,
    do:
      assert(
        %{failure: 0} =
          Oban.drain_queue(queue: :notifications, with_safety: false, with_recursion: true)
      )

  defp invitation(id), do: Communities.get_group_invitation!(id, authorize?: false)
  defp uuid(id), do: Ecto.UUID.dump!(id)

  defp migrate(operation) do
    Ecto.Migration.Runner.run(
      Repo,
      Repo.config(),
      @version,
      @migration,
      :forward,
      operation,
      operation,
      log: false
    )
  end
end
