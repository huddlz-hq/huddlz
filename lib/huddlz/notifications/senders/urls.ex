defmodule Huddlz.Notifications.Senders.Urls do
  @moduledoc """
  Shared URL builders for notification payloads. Falls back to a
  sensible browse-by destination when payload keys are missing so
  emails always link somewhere useful.
  """

  use HuddlzWeb, :verified_routes

  @spec huddl_url(map()) :: String.t()
  def huddl_url(%{"target_path" => "/notifications"}), do: url(~p"/notifications")

  def huddl_url(%{"group_slug" => slug, "huddl_id" => id})
      when is_binary(slug) and is_binary(id) do
    url(~p"/groups/#{slug}/huddlz/#{id}")
  end

  def huddl_url(%{"group_slug" => slug}) when is_binary(slug), do: url(~p"/groups/#{slug}")
  def huddl_url(_), do: url(~p"/discover")

  @doc "A report in the administrators' queue, open for review."
  @spec report_url(map()) :: String.t()
  def report_url(payload) do
    id = payload["report_id"]
    url(~p"/admin/reports?#{[review: id]}") <> "#report-#{id}"
  end

  @spec group_url(map()) :: String.t()
  def group_url(%{"group_slug" => slug}) when is_binary(slug), do: url(~p"/groups/#{slug}")
  def group_url(_), do: url(~p"/discover?#{[scope: "groups"]}")
end
