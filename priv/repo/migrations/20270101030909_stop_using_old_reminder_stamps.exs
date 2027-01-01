defmodule Huddlz.Repo.Migrations.StopUsingOldReminderStamps do
  @moduledoc """
  `huddlz.reminder_24h_sent_at` and `reminder_1h_sent_at` are no longer used.

  Nothing is dropped yet: the release before this one reads both columns until
  the deploy has switched over. A later migration drops them.
  """

  use Ecto.Migration

  def up, do: :ok
  def down, do: :ok
end
