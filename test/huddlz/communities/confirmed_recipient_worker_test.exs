defmodule Huddlz.Communities.ConfirmedRecipientWorkerTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker
  alias Huddlz.Communities.GroupInvitation.EmailToken
  alias Huddlz.Notifications

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))

    invitation =
      Communities.invite_to_group_by_email!(group.id, "confirmed@example.com", :member,
        actor: owner
      )

    recipient = generate(user(email: "confirmed@example.com"))
    job = %Oban.Job{args: %{"user_id" => recipient.id, "email" => "confirmed@example.com"}}
    %{owner: owner, invitation: invitation, recipient: recipient, job: job}
  end

  test "confirmation retries expose one invitation and one notification", context do
    assert :ok = ConfirmedRecipientWorker.perform(context.job)
    assert :ok = ConfirmedRecipientWorker.perform(context.job)

    assert [invitation] = Communities.group_invitations_for_actor!(actor: context.recipient)
    assert invitation.id == context.invitation.id
    assert invitation.status == :pending
    assert [_notification] = Notifications.list_for_user!(actor: context.recipient)
  end

  test "confirmation does not revive a revoked invitation", context do
    Communities.revoke_group_invitation!(context.invitation, actor: context.owner)

    assert :ok = ConfirmedRecipientWorker.perform(context.job)
    assert [] = Communities.group_invitations_for_actor!(actor: context.recipient)
    assert [] = Notifications.list_for_user!(actor: context.recipient)
  end

  test "a password reset proves the address and brings in the waiting invitation", context do
    account = generate(user_with_password(email: "reset@example.com"))
    assert is_nil(account.confirmed_at)

    invitation =
      Communities.invite_to_group_by_email!(context.invitation.group_id, account.email, :member,
        actor: context.owner
      )

    assert is_nil(invitation.invitee_id)
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)

    :ok = PasswordReset.request(account.email)
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)
    assert_received {:email, %Swoosh.Email{subject: "Reset your password"} = email}
    [_, reset_token] = Regex.run(~r{/reset/([^\s"'<>]+)}, email.html_body)

    account
    |> Ash.Changeset.for_update(:reset_password_with_token, %{
      reset_token: reset_token,
      password: "ChangedPassword123!",
      password_confirmation: "ChangedPassword123!"
    })
    |> Ash.update!(authorize?: false)

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)

    assert [claimed] = Communities.group_invitations_for_actor!(actor: account)
    assert claimed.id == invitation.id
  end

  test "an unconfirmed account cannot claim an invitation to its address", context do
    Ash.Seed.update!(context.recipient, %{confirmed_at: nil})

    assert :ok = ConfirmedRecipientWorker.perform(context.job)

    assert %{invitee_id: nil} =
             Communities.get_group_invitation!(context.invitation.id, authorize?: false)
  end

  test "an invitation opened from its email is announced once, when the address is confirmed",
       context do
    Ash.Seed.update!(context.recipient, %{confirmed_at: nil})
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_safety: false)
    assert_received {:email, %Swoosh.Email{subject: "Invitation to " <> _}}
    token = EmailToken.sign(context.invitation)

    assert {:ok, _claimed} =
             Communities.open_email_group_invitation(token, actor: context.recipient)

    assert [] = Notifications.list_for_user!(actor: context.recipient)

    Ash.Seed.update!(context.recipient, %{confirmed_at: DateTime.utc_now()})
    assert :ok = ConfirmedRecipientWorker.perform(context.job)
    assert :ok = ConfirmedRecipientWorker.perform(context.job)

    assert [notification] = Notifications.list_for_user!(actor: context.recipient)
    assert notification.payload["invitation_id"] == context.invitation.id

    # The address already holds the invitation email it was opened from.
    assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_safety: false)
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _}}
  end

  test "an archived group's invitation does not hold back another group's", context do
    active_group = generate(group(actor: context.owner, is_public: false))

    active_invitation =
      Communities.invite_to_group_by_email!(active_group.id, "confirmed@example.com", :member,
        actor: context.owner
      )

    archived_group = Ash.get!(Group, context.invitation.group_id, authorize?: false)
    Communities.archive_group!(archived_group, actor: context.owner)

    assert :ok = ConfirmedRecipientWorker.perform(context.job)

    assert [invitation] = Communities.group_invitations_for_actor!(actor: context.recipient)
    assert invitation.id == active_invitation.id
  end

  test "confirmation proof for another email cannot claim the recipient's invitation", context do
    job = %{context.job | args: %{context.job.args | "email" => "previous@example.com"}}

    assert :ok = ConfirmedRecipientWorker.perform(job)
    assert [] = Communities.group_invitations_for_actor!(actor: context.recipient)
    assert [] = Notifications.list_for_user!(actor: context.recipient)
  end
end
