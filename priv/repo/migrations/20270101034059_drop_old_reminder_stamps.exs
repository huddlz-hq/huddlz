defmodule Huddlz.Repo.Migrations.DropOldReminderStamps do
  @moduledoc """
  Drops the columns that `StopUsingOldReminderStamps` left in place. Written by
  hand: the resource snapshot already leaves them out.
  """

  use Ecto.Migration

  def change do
    alter table(:huddlz) do
      remove :reminder_24h_sent_at, :utc_datetime_usec
      remove :reminder_1h_sent_at, :utc_datetime_usec
    end
  end
end
