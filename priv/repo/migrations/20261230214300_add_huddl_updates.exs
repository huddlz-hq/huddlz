defmodule Huddlz.Repo.Migrations.AddHuddlUpdates do
  @moduledoc """
  Adds the updates organizers send, when each person agreed to the rules check, and
  the words the check held for staff.
  """

  use Ecto.Migration

  def up do
    create table(:huddl_updates, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :body, :text, null: false

      add :sent_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :huddl_id,
          references(:huddlz,
            column: :id,
            name: "huddl_updates_huddl_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false

      add :author_id, :uuid, null: false
    end

    create index(:huddl_updates, [:huddl_id, :sent_at])

    alter table(:users) do
      add :rules_check_agreed_at, :utc_datetime_usec
    end

    alter table(:huddl_updates) do
      modify :author_id,
             references(:users,
               column: :id,
               name: "huddl_updates_author_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )
    end

    alter table(:account_reports) do
      add :held_words, :text
      add :held_as, :text
    end

    alter table(:account_reports) do
      modify :reporter_id, :uuid, null: true
    end

    create table(:huddl_updates_versions, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :version_action_type, :text, null: false
      add :version_action_name, :text, null: false
      add :impersonation_id, :uuid

      add :impersonator_id,
          references(:users,
            column: :id,
            name: "huddl_updates_versions_impersonator_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )

      add :automatic?, :boolean
      add :version_source_id, :uuid, null: false
      add :changes, :map

      add :version_inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :version_updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :actor_id,
          references(:users,
            column: :id,
            name: "huddl_updates_versions_actor_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all,
            on_update: :update_all
          )
    end

    create index(:huddl_updates_versions, [:version_inserted_at])
  end

  def down do
    # The releases before this one can't open an inbox that holds these.
    execute "DELETE FROM notifications WHERE trigger IN ('organizer_update', 'words_held')"

    drop_if_exists index(:huddl_updates_versions, [:version_inserted_at])

    drop constraint(:huddl_updates_versions, "huddl_updates_versions_actor_id_fkey")

    drop constraint(:huddl_updates_versions, "huddl_updates_versions_impersonator_id_fkey")

    drop table(:huddl_updates_versions)

    # Fails while held words are on file, rather than deleting what staff may still need.
    alter table(:account_reports) do
      modify :reporter_id, :uuid, null: false
    end

    alter table(:account_reports) do
      remove :held_as
      remove :held_words
    end

    drop constraint(:huddl_updates, "huddl_updates_author_id_fkey")

    drop constraint(:huddl_updates, "huddl_updates_huddl_id_fkey")

    alter table(:huddl_updates) do
      modify :author_id, :uuid
    end

    alter table(:users) do
      remove :rules_check_agreed_at
    end

    drop_if_exists index(:huddl_updates, [:huddl_id, :sent_at])

    drop table(:huddl_updates)
  end
end
