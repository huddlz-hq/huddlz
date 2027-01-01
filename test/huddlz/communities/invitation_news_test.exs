defmodule Huddlz.Communities.InvitationNewsTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation.EmailToken

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))
    Phoenix.PubSub.subscribe(Huddlz.PubSub, "group_invitation:group:#{group.id}")
    %{owner: owner, group: group}
  end

  test "organizers hear of an emailed invitation that opening it settles", ctx do
    invitation = invite_by_email(ctx, "new-maker@example.com")
    recipient = generate(user(email: "new-maker@example.com"))
    generate(group_member(group_id: ctx.group.id, user_id: recipient.id, actor: ctx.owner))

    assert {:ok, %{status: :already_member}} = open(invitation, recipient)
    assert_received {:invitation_changed, id} when id == invitation.id
  end

  # The page that opens it follows this news, and would open it again each time.
  test "opening an emailed invitation before confirming is no news", ctx do
    invitation = invite_by_email(ctx, "new-maker@example.com")
    unconfirmed = generate(user(email: "new-maker@example.com", confirmed_at: nil))

    assert {:ok, %{status: :pending, invitee_id: nil}} = open(invitation, unconfirmed)
    refute_received {:invitation_changed, _id}
  end

  test "organizers hear of an invitation that leaves with its account", ctx do
    invitee =
      Ash.Seed.update!(generate(user_with_password()), %{confirmed_at: DateTime.utc_now()})

    invitation = Communities.invite_to_group!(ctx.group.id, invitee.id, :member, actor: ctx.owner)
    assert_received {:invitation_changed, _id}

    Accounts.delete_account!(invitee, "Password123!", actor: invitee)
    assert_received {:invitation_changed, id} when id == invitation.id
  end

  defp invite_by_email(ctx, email) do
    invitation =
      Communities.invite_to_group_by_email!(ctx.group.id, email, :member, actor: ctx.owner)

    assert_received {:invitation_changed, _id}
    invitation
  end

  defp open(invitation, actor),
    do: Communities.open_email_group_invitation(EmailToken.sign(invitation), actor: actor)
end
