defmodule HuddlzWeb.GroupRole do
  @moduledoc "Shared display names for group membership roles and invitations to them."

  def label(:owner), do: "Owner"
  def label(:organizer), do: "Organizer"
  def label(:member), do: "Member"
  def label(_), do: nil

  @doc "An invitation's status, as the person invited reads it."
  def invitation_label(:pending), do: "Awaiting response"
  def invitation_label(:accepted), do: "Accepted"
  def invitation_label(:declined), do: "Declined"
  def invitation_label(:already_member), do: "Already a group member"
  def invitation_label(:revoked), do: "Revoked"
  def invitation_label(:expired), do: "Expired"
  def invitation_label(:superseded), do: "Combined with your other invitation"
end
