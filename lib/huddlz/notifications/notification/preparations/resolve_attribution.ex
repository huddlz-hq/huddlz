defmodule Huddlz.Notifications.Notification.Preparations.ResolveAttribution do
  @moduledoc "Resolves stored notification attribution before it reaches the inbox."
  use Ash.Resource.Preparation

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications.{Attribution, SeriesReference, Summary, Triggers, UpdateReference}

  @impl true
  def prepare(query, _opts, %{actor: actor}) do
    Ash.Query.after_action(query, fn _query, notifications ->
      payloads = Attribution.resolve_many(Enum.map(notifications, & &1.payload), actor)

      messages =
        Enum.zip_with(notifications, payloads, &{String.to_existing_atom(&1.trigger), &2})

      resolved =
        messages
        |> SeriesReference.resolve_many(actor)
        |> UpdateReference.resolve_many(actor)
        |> Enum.map(&for_staff(&1, User.admin?(actor)))

      {:ok, Enum.zip_with(notifications, resolved, &resolve/2)}
    end)
  end

  # What staff were told isn't for someone who has left them.
  defp for_staff({trigger, _payload} = message, false = _admin?),
    do: if(Triggers.for_staff?(trigger), do: :staff_only, else: message)

  defp for_staff(message, _admin?), do: message

  defp resolve(notification, :staff_only) do
    %{notification | title: "For huddlz staff", description: nil, source_url: nil, payload: %{}}
  end

  defp resolve(notification, :unavailable) do
    %{notification | title: "Huddl update", description: nil, source_url: nil, payload: %{}}
  end

  defp resolve(notification, {trigger, payload}) do
    if notification.payload == payload and notification.trigger == to_string(trigger) do
      notification
    else
      summary = Summary.summarize(trigger, payload)

      notification
      |> Map.merge(summary)
      |> Map.merge(%{trigger: to_string(trigger), payload: payload})
    end
  end
end
