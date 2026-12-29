defmodule Huddlz.Notifications.Senders.RsvpNames do
  @moduledoc """
  The end of an organizer's email about an RSVP (E1, E2). An organizer who is
  going learns who it was and can see the rest on the huddl page. One who is
  not gets the count and why there is no name (ADR-0008).
  """

  alias Huddlz.Notifications.Senders.Urls

  @spec closing(map()) :: map()
  def closing(%{"rsvper_display_name" => _name} = payload),
    do: %{action: {"See who's coming", Urls.huddl_url(payload)}}

  def closing(payload) do
    %{
      action: {"Open the huddl", Urls.huddl_url(payload)},
      aside: [going(payload["going_count"]), "Names are shown only to people who are going."]
    }
  end

  defp going(1), do: "1 person is going now. "
  defp going(count) when is_integer(count), do: "#{count} people are going now. "
  defp going(_unknown), do: ""
end
