defmodule Huddlz.Communities.InvitationAddressCollisionTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker
  alias Huddlz.Communities.GroupInvitation.EmailToken
  alias Huddlz.Notifications

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))
    %{owner: owner, group: group}
  end

  test "confirming an address retires the duplicate and delivers the next group's invitation",
       %{owner: owner, group: group} do
    address = "new@example.com"
    duplicate = Communities.invite_to_group_by_email!(group.id, address, :member, actor: owner)
    account = generate(user_with_password(email: address))

    assert_received {:email, %Swoosh.Email{subject: "Confirm your email address"} = mail}
    [url] = mail.html_body |> Floki.parse_fragment!() |> Floki.attribute("a", "href")
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()

    # An account can already hold an invitation under a previously confirmed address.
    old = Ash.Seed.update!(account, %{email: "old@example.com", confirmed_at: DateTime.utc_now()})
    bound = Communities.invite_to_group!(group.id, old.id, :organizer, actor: owner)

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)
    assert_invitation_mail(group, "old@example.com")
    assert_invitation_mail(group, address)

    other_group = generate(group(actor: owner, is_public: false))
    other = Communities.invite_to_group_by_email!(other_group.id, address, :member, actor: owner)
    account = Ash.Seed.update!(old, %{email: address, confirmed_at: nil})

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)
    assert_invitation_mail(other_group, address)

    assert {:ok, _} =
             Communities.open_email_group_invitation(EmailToken.sign(other), actor: account)

    strategy = AshAuthentication.Info.strategy!(User, :confirm_new_user)
    assert {:ok, _} = AshAuthentication.Strategy.action(strategy, :confirm, %{"confirm" => token})

    result = Oban.drain_queue(queue: :notifications, with_recursion: true, with_scheduled: true)
    ids = [bound.id, other.id] |> Enum.sort()

    inbox_ids =
      Notifications.list_for_user!(actor: account)
      |> Enum.map(& &1.payload["invitation_id"])
      |> Enum.sort()

    assert inbox_ids == ids
    assert %{success: 1, failure: 0, discard: 0} = result

    assert :ok = confirm_invitations(account)

    pending = Communities.group_invitations_for_actor!(actor: account)

    assert Enum.sort(Enum.map(pending, &{&1.id, &1.role, &1.status})) ==
             Enum.sort([{bound.id, :organizer, :pending}, {other.id, :member, :pending}])

    recipient_id = account.id

    assert %{
             status: :superseded,
             invitee_id: ^recipient_id,
             announced_at: nil,
             responded_at: %DateTime{}
           } =
             Communities.get_group_invitation!(duplicate.id, actor: owner)

    assert %{failure: 0} = Oban.drain_queue(queue: :notifications)
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _}}
  end

  test "a link opened before the workers keeps the owner's organizer offer on the existing invitation",
       %{owner: owner, group: group} do
    organizer = generate(user())
    Communities.add_member!(group.id, organizer.id, "organizer", actor: owner)
    account = generate(user())
    address = "next@example.com"
    offer = Communities.invite_to_group_by_email!(group.id, address, :organizer, actor: owner)
    bound = Communities.invite_to_group!(group.id, account.id, :member, actor: organizer)
    account = Ash.Seed.update!(account, %{email: address})

    assert {:ok, %{status: :superseded}} =
             Communities.open_email_group_invitation(EmailToken.sign(offer), actor: account)

    assert [kept] = Communities.group_invitations_for_actor!(actor: account)
    assert kept.id == bound.id
    assert kept.role == :organizer
    assert kept.inviter_id == owner.id
    assert kept.expires_at == offer.expires_at
    assert :ok = confirm_invitations(account)
    notices = Notifications.list_for_user!(actor: account)
    assert Enum.map(notices, & &1.payload["invitation_id"]) == [bound.id, bound.id]
    assert Enum.sort(Enum.map(notices, & &1.payload["role"])) == ["member", "organizer"]

    # A previously opened invitation must also honor the role currently being offered.
    assert {:error, _} = Communities.revoke_group_invitation(bound, actor: organizer)
    Communities.accept_group_invitation!(bound, actor: account)

    assert %{role: :organizer} =
             Communities.get_group_member!(group.id, account.id, actor: account)
  end

  test "an expired organizer offer does not displace a current member invitation",
       %{owner: owner, group: group} do
    account = generate(user())
    address = "next@example.com"
    bound = Communities.invite_to_group!(group.id, account.id, :organizer, actor: owner)
    Ash.Seed.update!(bound, %{expires_at: DateTime.add(DateTime.utc_now(), -1)})
    offer = Communities.invite_to_group_by_email!(group.id, address, :member, actor: owner)
    account = Ash.Seed.update!(account, %{email: address})

    assert :ok = confirm_invitations(account)

    assert %{status: :expired} = Communities.get_group_invitation!(bound.id, actor: owner)

    assert %{status: :pending, role: :member, invitee_id: id} =
             Communities.get_group_invitation!(offer.id, actor: owner)

    assert id == account.id
  end

  test "equivalent offers keep the later deadline without a second announcement",
       %{owner: owner, group: group} do
    account = generate(user())
    address = "later@example.com"
    bound = Communities.invite_to_group!(group.id, account.id, :member, actor: owner)
    offer = Communities.invite_to_group_by_email!(group.id, address, :member, actor: owner)
    account = Ash.Seed.update!(account, %{email: address})

    assert :ok = confirm_invitations(account)
    assert [kept] = Communities.group_invitations_for_actor!(actor: account)
    assert kept.id == bound.id
    assert kept.expires_at == offer.expires_at
    assert kept.announced_at == bound.announced_at

    version =
      Repo.one!(
        from v in GroupInvitation.Version,
          where:
            v.version_source_id == ^bound.id and v.version_action_name == :retain_invitation_offer
      )

    assert version.automatic?
    assert is_nil(version.actor_id)
  end

  test "an invitation can reach its recipient after its original organizer closes their account",
       %{owner: owner, group: group} do
    organizer = generate(user(hashed_password: Bcrypt.hash_pwd_salt("Password123!")))
    Communities.add_member!(group.id, organizer.id, "organizer", actor: owner)
    address = "future-recipient@example.com"
    invite = Communities.invite_to_group_by_email!(group.id, address, :member, actor: organizer)

    Huddlz.Accounts.delete_account!(organizer, "Password123!", actor: organizer)
    account = generate(user(email: address))

    assert :ok = confirm_invitations(account)
    assert [delivered] = Communities.group_invitations_for_actor!(actor: account)
    assert delivered.id == invite.id
    assert delivered.inviter_id == organizer.id
  end

  defp confirm_invitations(account) do
    ConfirmedRecipientWorker.perform(%Oban.Job{
      args: %{"user_id" => account.id, "email" => to_string(account.email)}
    })
  end

  defp assert_invitation_mail(group, address) do
    subject = "Invitation to #{group.name}"
    assert_received {:email, %Swoosh.Email{subject: ^subject, to: [{_, ^address}]}}
  end
end
