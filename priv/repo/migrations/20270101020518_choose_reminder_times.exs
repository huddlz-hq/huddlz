defmodule Huddlz.Repo.Migrations.ChooseReminderTimes do
  @moduledoc """
  Gives everyone the times they hear about huddlz ahead at: a week before one
  they haven't RSVPd to, and a day and an hour before one they're going to.
  Whoever had turned off the email about new huddlz doesn't get the first.
  """

  use Ecto.Migration

  def up do
    alter table(:users) do
      add :coming_up_times, {:array, :bigint}, null: false, default: [10_080]
      add :reminder_times, {:array, :bigint}, null: false, default: [1440, 60]
    end

    alter table(:huddlz) do
      add :reminded_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
    end

    execute """
    UPDATE users SET coming_up_times = '{}'
    WHERE notification_preferences ->> 'huddl_new' = 'false'
    """

    ignore_in_sitemap(["reminder_24h_sent_at", "reminder_1h_sent_at", "reminded_at"])
  end

  def down do
    ignore_in_sitemap(["reminder_24h_sent_at", "reminder_1h_sent_at"])

    alter table(:huddlz) do
      remove :reminded_at
    end

    alter table(:users) do
      remove :reminder_times
      remove :coming_up_times
    end
  end

  # Sending reminders doesn't change what a huddl's page says, so it must not
  # change the date the sitemap gives for it.
  defp ignore_in_sitemap(stamps) do
    ignored =
      Enum.map_join(
        ["updated_at", "sitemap_modified_at", "group_location_id" | stamps],
        ", ",
        &"'#{&1}'"
      )

    execute """
    CREATE OR REPLACE FUNCTION track_huddl_sitemap_content() RETURNS trigger AS $$
    BEGIN
      IF TG_OP = 'INSERT' THEN
        NEW.sitemap_modified_at := NEW.updated_at;
      ELSIF (to_jsonb(NEW) - ARRAY[#{ignored}])
         IS DISTINCT FROM
            (to_jsonb(OLD) - ARRAY[#{ignored}]) THEN
        NEW.sitemap_modified_at := NEW.updated_at;
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """
  end
end
