defmodule Huddlz.Notifications.Senders.RsvpNames do
  @moduledoc """
  The end of an organizer's email about an RSVP (E1, E2). An organizer who is
  going learns who it was and can see the rest on the huddl page. One who is
  not gets the count and why there is no name (ADR-0008).
  """

  alias Huddlz.Communities
  alias Huddlz.Notifications.Senders.Urls

  @spec closing(map()) :: map()
  def closing(%{"rsvper_display_name" => _name} = payload),
    do: %{action: {"See who's coming", Urls.huddl_url(payload)}}

  def closing(payload) do
    %{
      action: {"Open the huddl", Urls.huddl_url(payload)},
      aside: [going(payload["huddl_id"]), "Names are shown only to people who are going."]
    }
  end

  defp going(nil), do: ""

  defp going(huddl_id) do
    case Communities.get_huddl!(huddl_id, load: [:rsvp_count], authorize?: false).rsvp_count do
      1 -> "1 person is going now. "
      count -> "#{count} people are going now. "
    end
  end
end
