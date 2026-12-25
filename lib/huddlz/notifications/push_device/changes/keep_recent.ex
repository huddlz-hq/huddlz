defmodule Huddlz.Notifications.PushDevice.Changes.KeepRecent do
  @moduledoc """
  Keeps a person's ten most recently registered phones and drops the rest, so
  no account can make every notification fan out without limit. `HoldAccount`
  keeps two of their phones from registering at once and each missing the other.
  """

  use Ash.Resource.Change

  alias Huddlz.Notifications.PushDevice

  require Ash.Query

  @limit 10

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, device ->
      kept =
        PushDevice
        |> Ash.Query.filter(user_id == ^device.user_id)
        |> Ash.Query.sort(registered_at: :desc)
        |> Ash.Query.limit(@limit)
        |> Ash.Query.select([:id])
        |> Ash.read!(authorize?: false)
        |> Enum.map(& &1.id)

      PushDevice
      |> Ash.Query.filter(user_id == ^device.user_id and id not in ^kept)
      |> Ash.bulk_destroy!(:unregister, %{}, authorize?: false)

      {:ok, device}
    end)
  end
end
