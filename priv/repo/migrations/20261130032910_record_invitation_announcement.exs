defmodule Huddlz.Repo.Migrations.RecordInvitationAnnouncement do
  use Ecto.Migration

  @worker "Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker"

  def up do
    alter table(:group_invitations) do
      add_if_not_exists :announced_at, :utc_datetime_usec
      add_if_not_exists :link_opened_at, :utc_datetime_usec
    end

    # The old action committed the binding before it wrote the inbox entry.
    # Only a receipt for this invitation and recipient proves an announcement.
    execute("""
    UPDATE group_invitations i SET announced_at = receipt.announced_at
    FROM (
      SELECT user_id, payload->>'invitation_id' AS invitation_id, min(inserted_at) AS announced_at
      FROM notifications WHERE trigger = 'group_invitation'
      GROUP BY user_id, payload->>'invitation_id'
    ) receipt
    WHERE i.announced_at IS NULL AND i.invitee_id = receipt.user_id
      AND i.id::text = receipt.invitation_id
    """)

    # People who have already confirmed may never run the confirmation action
    # again. Queue their normal delivery worker once for any missed invitations:
    # one bound to them and never announced, or one sent to their address that
    # was never bound because they confirmed by a route that did not look.
    execute("""
    INSERT INTO oban_jobs (queue, worker, args, max_attempts)
    SELECT 'notifications', '#{@worker}', jsonb_build_object('user_id', u.id, 'email', u.email), 5
    FROM users u
    WHERE u.confirmed_at IS NOT NULL AND u.deleted_at IS NULL AND u.suspended_at IS NULL
      AND EXISTS (
        SELECT 1 FROM group_invitations i JOIN groups g ON g.id = i.group_id
        WHERE ((i.invitee_id = u.id AND i.announced_at IS NULL)
               OR (i.invitee_id IS NULL AND i.email = u.email))
          AND i.status = 'pending' AND i.expires_at > now() AND g.archived_at IS NULL
      )
      AND NOT EXISTS (
        SELECT 1 FROM oban_jobs j WHERE j.worker = '#{@worker}'
          AND j.args = jsonb_build_object('user_id', u.id, 'email', u.email)
          AND j.state IN ('available', 'scheduled', 'executing', 'retryable')
      )
    """)
  end

  def down do
    alter table(:group_invitations) do
      remove :link_opened_at
      remove :announced_at
    end
  end
end
