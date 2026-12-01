defmodule Huddlz.Repo.Migrations.RecordInvitationAnnouncement do
  use Ecto.Migration

  def up do
    alter table(:group_invitations) do
      add_if_not_exists :announced_at, :utc_datetime_usec
      add_if_not_exists :link_opened_at, :utc_datetime_usec
    end

    alter table(:notifications) do
      add_if_not_exists :legacy_invitation_copy, :boolean
    end

    # Keep every historical inbox entry, including its ID and read state.
    # Only the first copy participates in the identity used by both releases.
    execute("""
    WITH copies AS (
      SELECT id, row_number() OVER (
        PARTITION BY user_id, payload->>'invitation_id' ORDER BY inserted_at, id
      ) AS position
      FROM notifications
      WHERE trigger = 'group_invitation' AND payload->>'invitation_id' IS NOT NULL
        AND legacy_invitation_copy IS NULL
    )
    UPDATE notifications n SET legacy_invitation_copy = true
    FROM copies WHERE copies.position > 1 AND copies.id = n.id
    """)

    create_if_not_exists unique_index(:notifications, [:user_id, "(payload->>'invitation_id')"],
                           name: :notifications_one_group_invitation,
                           where:
                             "trigger = 'group_invitation' AND legacy_invitation_copy IS NULL"
                         )

    execute("""
    UPDATE group_invitations i SET announced_at = n.inserted_at
    FROM notifications n JOIN users u ON u.id = n.user_id
    WHERE i.announced_at IS NULL AND u.confirmed_at IS NOT NULL
      AND n.user_id = i.invitee_id AND n.trigger = 'group_invitation'
      AND n.payload->>'invitation_id' = i.id::text AND n.legacy_invitation_copy IS NULL
    """)
  end

  def down do
    drop_if_exists index(:notifications, [], name: :notifications_one_group_invitation)
    alter table(:notifications), do: remove(:legacy_invitation_copy)

    alter table(:group_invitations) do
      remove :link_opened_at
      remove :announced_at
    end
  end
end
