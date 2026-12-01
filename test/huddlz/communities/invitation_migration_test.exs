defmodule Huddlz.Communities.InvitationMigrationTest do
  use Huddlz.DataCase, async: false

  alias Ecto.Migration.Runner
  alias Huddlz.Accounts.Confirmation
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Notifications

  @version 20_261_130_032_910
  @migration Huddlz.Repo.Migrations.RecordInvitationAnnouncement

  setup_all do
    unless Code.ensure_loaded?(@migration),
      do: Code.require_file("priv/repo/migrations/#{@version}_record_invitation_announcement.exs")

    :ok
  end

  test "up/up/down/up preserves actual announcements and delivers missed pending invitations" do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))
    told = generate(user())
    missed = generate(user())
    waiting = generate(user(confirmed_at: nil))
    registered_later = generate(user())

    announced = Communities.invite_to_group!(group.id, told.id, :member, actor: owner)
    [receipt] = Notifications.list_for_user!(actor: told)
    missed_invite = bound_without_announcement(group, owner, missed)
    waiting_invite = bound_without_announcement(group, owner, waiting)
    # Invited by email before the account existed; the account confirmed by a
    # route that never looked for invitations, so this one was never bound.
    unbound_invite = unbound_for_address(group, owner, registered_later)
    drain()
    assert_email(told)

    # Neither another recipient's row nor another trigger proves delivery.
    for {recipient, trigger} <- [{owner, "group_invitation"}, {missed, "password_changed"}] do
      Notifications.create_notification!(
        %{
          user_id: recipient.id,
          trigger: trigger,
          title: "Earlier notice",
          payload: %{"invitation_id" => missed_invite.id}
        },
        authorize?: false
      )
    end

    migrate(:down)
    for direction <- [:up, :up, :down, :up], do: migrate(direction)
    assert reload(announced).announced_at == receipt.inserted_at
    refute reload(missed_invite).announced_at
    refute reload(waiting_invite).announced_at
    refute reload(unbound_invite).announced_at

    drain()
    assert_announced(missed_invite, missed)
    assert_email(missed)
    assert_announced(unbound_invite, registered_later)
    assert_email(registered_later)
    assert [] = Communities.group_invitations_for_actor!(actor: waiting)
    assert [] = notices(waiting)

    {:ok, token} = Confirmation.mint(waiting)

    confirmed =
      waiting
      |> Ash.Changeset.for_update(:confirm, %{confirm: token})
      |> Ash.update!(authorize?: false)

    drain()
    assert_announced(waiting_invite, confirmed)
    assert_email(confirmed)
    assert_announced(announced, told)
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _}}
  end

  defp bound_without_announcement(group, owner, user) do
    Ash.Seed.seed!(GroupInvitation, %{
      group_id: group.id,
      inviter_id: owner.id,
      invitee_id: user.id,
      email: user.email,
      role: :member,
      status: :pending,
      expires_at: DateTime.add(DateTime.utc_now(), 7, :day)
    })
  end

  defp unbound_for_address(group, owner, user) do
    Ash.Seed.seed!(GroupInvitation, %{
      group_id: group.id,
      inviter_id: owner.id,
      email: user.email |> to_string() |> String.upcase(),
      role: :member,
      status: :pending,
      expires_at: DateTime.add(DateTime.utc_now(), 7, :day)
    })
  end

  defp assert_announced(invitation, user) do
    id = invitation.id
    assert [%{id: ^id}] = Communities.group_invitations_for_actor!(actor: user)
    assert [%{payload: %{"invitation_id" => ^id}}] = notices(user)
    assert reload(invitation).announced_at
  end

  defp notices(user),
    do:
      Notifications.list_for_user!(actor: user)
      |> Enum.filter(&(&1.trigger == "group_invitation"))

  defp reload(invitation), do: Communities.get_group_invitation!(invitation.id, authorize?: false)

  defp assert_email(user) do
    address = to_string(user.email)
    assert_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
    refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
  end

  defp drain,
    do:
      assert(
        %{failure: 0} =
          Oban.drain_queue(queue: :notifications, with_safety: false, with_recursion: true)
      )

  defp migrate(op),
    do: Runner.run(Repo, Repo.config(), @version, @migration, :forward, op, op, log: false)
end
