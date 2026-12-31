defmodule Huddlz.Repo.Migrations.AddHuddlChat do
  @moduledoc "Adds the chat on each huddl's page, and the reports people make about its messages."

  use Ecto.Migration

  def up do
    create table(:huddl_message_reports, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :reason, :text, null: false

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :message_id, :uuid, null: false

      add :reporter_id,
          references(:users,
            column: :id,
            name: "huddl_message_reports_reporter_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false
    end

    create unique_index(:huddl_message_reports, [:message_id, :reporter_id],
             name: "huddl_message_reports_once_each_index"
           )

    create table(:huddl_messages_versions, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :version_action_type, :text, null: false
      add :version_action_name, :text, null: false
      add :impersonation_id, :uuid

      add :impersonator_id,
          references(:users,
            column: :id,
            name: "huddl_messages_versions_impersonator_id_fkey",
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
            name: "huddl_messages_versions_actor_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all,
            on_update: :update_all
          )
    end

    create index(:huddl_messages_versions, [:version_inserted_at])

    create table(:huddl_messages, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :body, :text, null: false

      add :sent_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :huddl_id, :uuid, null: false
      add :author_id, :uuid, null: false
    end

    alter table(:huddl_message_reports) do
      modify :message_id,
             references(:huddl_messages,
               column: :id,
               name: "huddl_message_reports_message_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )
    end

    alter table(:huddl_messages) do
      modify :huddl_id,
             references(:huddlz,
               column: :id,
               name: "huddl_messages_huddl_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )

      modify :author_id,
             references(:users,
               column: :id,
               name: "huddl_messages_author_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )
    end

    create index(:huddl_messages, [:huddl_id, :sent_at])
  end

  def down do
    # The releases before this one can't open an inbox or a report that holds these.
    execute "DELETE FROM notifications WHERE trigger IN ('chat_messages', 'message_reported', 'account_reported')"

    execute "UPDATE account_reports SET reason = 'other' WHERE reason IN ('threat', 'harassment')"

    drop_if_exists index(:huddl_messages, [:huddl_id, :sent_at])

    drop constraint(:huddl_messages, "huddl_messages_author_id_fkey")

    drop constraint(:huddl_messages, "huddl_messages_huddl_id_fkey")

    alter table(:huddl_messages) do
      modify :author_id, :uuid
      modify :huddl_id, :uuid
    end

    drop constraint(:huddl_message_reports, "huddl_message_reports_reporter_id_fkey")

    drop constraint(:huddl_message_reports, "huddl_message_reports_message_id_fkey")

    alter table(:huddl_message_reports) do
      modify :message_id, :uuid
    end

    drop table(:huddl_messages)

    drop_if_exists index(:huddl_messages_versions, [:version_inserted_at])

    drop constraint(:huddl_messages_versions, "huddl_messages_versions_actor_id_fkey")

    drop constraint(:huddl_messages_versions, "huddl_messages_versions_impersonator_id_fkey")

    drop table(:huddl_messages_versions)

    drop_if_exists unique_index(:huddl_message_reports, [:message_id, :reporter_id],
                     name: "huddl_message_reports_once_each_index"
                   )

    drop table(:huddl_message_reports)
  end
end
