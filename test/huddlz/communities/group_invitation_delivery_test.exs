defmodule Huddlz.Communities.GroupInvitationDeliveryTest do
  @moduledoc """
  How an invitation reaches a confirmed account when a step fails part-way or
  the two workers overlap. Failures are injected in the database, so the
  module runs alone.
  """
  use Huddlz.DataCase, async: false

  alias Ecto.Adapters.SQL
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker
  alias Huddlz.Communities.GroupInvitation.EmailToken
  alias Huddlz.Communities.GroupInvitation.EmailWorker
  alias Huddlz.Notifications
  alias Huddlz.Notifications.ObanQueue

  @address "recipient@example.com"

  defmodule FailingQueue do
    @behaviour Huddlz.Notifications.Queue

    @impl true
    def enqueue(_args), do: {:error, :queue_unavailable}
  end

  defmodule OverlappingQueue do
    @moduledoc "Runs the other worker at the moment this one queues its email."
    @behaviour Huddlz.Notifications.Queue

    @impl true
    def enqueue(args) do
      case Process.delete(:overlapping_worker) do
        nil -> :ok
        other_worker -> other_worker.()
      end

      ObanQueue.enqueue(args)
    end
  end

  setup do
    queue = Application.fetch_env!(:huddlz, :notification_queue)
    on_exit(fn -> Application.put_env(:huddlz, :notification_queue, queue) end)

    owner = generate(user())
    group = generate(group(actor: owner, is_public: false))
    invitation = Communities.invite_to_group_by_email!(group.id, @address, :member, actor: owner)

    %{owner: owner, group: group, invitation: invitation, queue: queue}
  end

  describe "a failure that may pass" do
    setup :confirmed_recipient

    test "while binding leaves the invitation for the confirmation worker's retry", context do
      fail_on("UPDATE", "group_invitations", "lock_not_available")
      assert {:error, _reason} = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [] = invitations(context.recipient)

      stop_failing("group_invitations")
      assert :ok = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [_invitation] = invitations(context.recipient)
    end

    test "while binding leaves the invitation for the email worker's retry", context do
      fail_on("UPDATE", "group_invitations", "lock_not_available")
      assert {:error, _reason} = EmailWorker.perform(context.email)
      assert [] = invitations(context.recipient)

      stop_failing("group_invitations")
      assert :ok = EmailWorker.perform(context.email)
      assert [_invitation] = invitations(context.recipient)
    end

    test "for one invitation does not hold back another's announcement", context do
      opened = open_link_from_another_group_before_confirming(context)

      fail_on("UPDATE", "group_invitations", "serialization_failure", context.invitation.id)
      assert {:error, _reason} = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [notification] = Notifications.list_for_user!(actor: context.recipient)
      assert notification.payload["invitation_id"] == opened.id
    end

    test "while writing to the inbox is retried until the account is told", context do
      open_link_before_confirming(context.invitation, context.recipient)

      fail_on("INSERT", "notifications", "serialization_failure")
      assert {:error, _reason} = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [] = Notifications.list_for_user!(actor: context.recipient)

      stop_failing("notifications")
      assert :ok = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [_notification] = Notifications.list_for_user!(actor: context.recipient)
    end

    test "while queueing the account's email leaves nothing half done", context do
      Application.put_env(:huddlz, :notification_queue, FailingQueue)
      assert {:error, _reason} = EmailWorker.perform(context.email)
      assert [] = invitations(context.recipient)
      assert [] = Notifications.list_for_user!(actor: context.recipient)

      Application.put_env(:huddlz, :notification_queue, context.queue)
      assert :ok = EmailWorker.perform(context.email)
      assert [_notification] = Notifications.list_for_user!(actor: context.recipient)
      assert [@address] = invitation_emails()
    end
  end

  describe "an account that confirmed before the link email went out" do
    setup :confirmed_recipient

    test "is emailed when it never opened a link", context do
      # Bound, but not yet told: where an interrupted worker used to leave it.
      Ash.Seed.update!(context.invitation, %{invitee_id: context.recipient.id})

      assert :ok = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [_notification] = Notifications.list_for_user!(actor: context.recipient)
      assert [@address] = invitation_emails()
    end

    test "an unannounced bound invitation is retired when its recipient already organizes the group",
         context do
      Ash.Seed.update!(context.invitation, %{invitee_id: context.recipient.id})

      Communities.add_member!(context.group.id, context.recipient.id, "organizer",
        actor: context.owner
      )

      assert :ok = ConfirmedRecipientWorker.perform(context.confirmation)
      assert :ok = ConfirmedRecipientWorker.perform(context.confirmation)
      assert [%{status: :already_member, announced_at: nil}] = invitations(context.recipient)

      refute Enum.any?(
               Notifications.list_for_user!(actor: context.recipient),
               &(&1.trigger == "group_invitation")
             )

      assert [] = invitation_emails()
    end

    test "is told once when both workers reach the invitation together", context do
      Application.put_env(:huddlz, :notification_queue, OverlappingQueue)

      Process.put(:overlapping_worker, fn ->
        ConfirmedRecipientWorker.perform(context.confirmation)
      end)

      assert :ok = EmailWorker.perform(context.email)
      assert [_notification] = Notifications.list_for_user!(actor: context.recipient)
      assert [@address] = invitation_emails()
    end
  end

  defp confirmed_recipient(context) do
    recipient = generate(user(email: @address))

    %{
      recipient: recipient,
      confirmation: %Oban.Job{args: %{"user_id" => recipient.id, "email" => @address}},
      email: %Oban.Job{args: %{"invitation_id" => context.invitation.id}}
    }
  end

  defp open_link_from_another_group_before_confirming(context) do
    Ash.Seed.update!(context.recipient, %{confirmed_at: nil})
    group = generate(group(actor: context.owner, is_public: false))

    invitation =
      Communities.invite_to_group_by_email!(group.id, @address, :member, actor: context.owner)

    open_link(invitation, context.recipient)
    Ash.Seed.update!(context.recipient, %{confirmed_at: DateTime.utc_now()})
    invitation
  end

  defp open_link_before_confirming(invitation, recipient) do
    Ash.Seed.update!(recipient, %{confirmed_at: nil})
    open_link(invitation, recipient)
    Ash.Seed.update!(recipient, %{confirmed_at: DateTime.utc_now()})
  end

  defp open_link(invitation, recipient) do
    {:ok, _opened} =
      Communities.open_email_group_invitation(EmailToken.sign(invitation), actor: recipient)
  end

  defp invitations(recipient), do: Communities.group_invitations_for_actor!(actor: recipient)

  # Delivers the queued account emails and returns who was sent an invitation.
  defp invitation_emails do
    Oban.drain_queue(queue: :notifications, with_safety: false)
    collect_invitation_emails([])
  end

  defp collect_invitation_emails(addresses) do
    receive do
      {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_name, address}]}} ->
        collect_invitation_emails([address | addresses])
    after
      0 -> addresses
    end
  end

  defp fail_on(event, table, condition, id \\ nil) do
    only = if id, do: "WHEN (OLD.id = '#{id}')", else: ""

    SQL.query!(Huddlz.Repo, """
    CREATE OR REPLACE FUNCTION fail_for_test() RETURNS trigger AS $$
    BEGIN
      RAISE EXCEPTION 'injected failure' USING ERRCODE = '#{condition}';
    END $$ LANGUAGE plpgsql
    """)

    SQL.query!(Huddlz.Repo, """
    CREATE TRIGGER fail_for_test BEFORE #{event} ON #{table}
    FOR EACH ROW #{only} EXECUTE FUNCTION fail_for_test()
    """)
  end

  defp stop_failing(table),
    do: SQL.query!(Huddlz.Repo, "DROP TRIGGER fail_for_test ON #{table}")
end
