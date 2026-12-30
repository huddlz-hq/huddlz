defmodule Huddlz.Communities.HuddlUpdateTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator
  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Accounts
  alias Huddlz.Accounts.{AccountReport, Mailbox, WordsBeingRead}
  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlUpdate
  alias Huddlz.RulesCheck.NotSent
  alias Huddlz.Vault

  require Ash.Query

  setup do
    owner = agreed(generate(user(display_name: "Olive Owner")))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    check_says("fine")
    %{owner: owner, group: group, huddl: huddl}
  end

  describe "who can write" do
    test "the group's owner and organizers, but not its members or anyone else", ctx do
      organizer = agreed(generate(user()))
      add(ctx.group, organizer, :organizer)
      member = agreed(generate(user()))
      add(ctx.group, member, :member)
      stranger = agreed(generate(user()))
      admin = agreed(generate(user(role: :admin)))

      assert {:ok, _update} = write(ctx.huddl, ctx.owner)
      assert {:ok, _update} = write(ctx.huddl, organizer)

      for person <- [member, stranger, admin, nil] do
        flush()
        assert {:error, %Ash.Error.Forbidden{}} = write(ctx.huddl, person)
        refute_received :words_read
      end
    end

    test "not staff who are looking at huddlz as the organizer", ctx do
      viewer = viewing(ctx.owner)

      assert {:error, %Ash.Error.Forbidden{}} = write(ctx.huddl, viewer)
      refute_received :words_read
    end

    test "not someone who stops being an organizer while their words are being read", ctx do
      organizer = agreed(generate(user()))
      role = add(ctx.group, organizer, :organizer)
      check_says("fine", nil, nil, fn -> Ash.Seed.update!(role, %{role: :member}) end)

      assert {:error, %Ash.Error.Forbidden{}} = write(ctx.huddl, organizer)
      assert_received :words_read
      assert updates() == []
    end
  end

  describe "which huddlz take updates" do
    test "not a draft, one that's cancelled, or one in an archived group", ctx do
      draft =
        generate(
          huddl(group_id: ctx.group.id, creator_id: ctx.owner.id, actor: ctx.owner, draft: true)
        )

      assert {:error, error} = write(draft, ctx.owner)
      assert Exception.message(error) =~ "Publish this huddl"

      cancelled =
        generate(huddl(group_id: ctx.group.id, creator_id: ctx.owner.id, actor: ctx.owner))

      Communities.cancel_huddl!(cancelled, nil, actor: ctx.owner)
      assert {:error, error} = write(cancelled, ctx.owner)
      assert Exception.message(error) =~ "This huddl was cancelled."

      Ash.Seed.update!(ctx.group, %{archived_at: DateTime.utc_now()})
      assert {:error, _error} = write(ctx.huddl, ctx.owner)
      assert updates() == []
    end

    test "not one that's cancelled while the words are being read", ctx do
      check_says("fine", nil, nil, fn ->
        Ash.Seed.update!(ctx.huddl, %{cancelled_at: DateTime.utc_now()})
      end)

      assert {:error, error} = write(ctx.huddl, ctx.owner)
      assert Exception.message(error) =~ "This huddl was cancelled."
      assert updates() == []
    end
  end

  describe "who can read" do
    test "people going and organizers, whatever else someone is", ctx do
      going = generate(user())
      Communities.rsvp_huddl!(ctx.huddl, actor: going)
      member = generate(user())
      add(ctx.group, member, :member)
      admin = generate(user(role: :admin))
      {:ok, _update} = write(ctx.huddl, ctx.owner)

      for person <- [ctx.owner, going], do: assert([%{body: "See you there"}] = read(ctx, person))
      for person <- [member, admin, nil], do: assert(read(ctx, person) == [])
    end

    test "nobody who can't open the huddl any more, even with a spot", ctx do
      going = generate(user())
      Communities.rsvp_huddl!(ctx.huddl, actor: going)
      {:ok, _update} = write(ctx.huddl, ctx.owner)
      Ash.Seed.update!(ctx.huddl, %{is_private: true})

      assert read(ctx, going) == []
    end

    test "a suspended organizer's updates stay, under a neutral name", ctx do
      {:ok, _update} = write(ctx.huddl, ctx.owner)
      going = generate(user())
      Communities.rsvp_huddl!(ctx.huddl, actor: going)
      Ash.Seed.update!(ctx.owner, %{suspended_at: DateTime.utc_now()})

      assert [%{author_name: "Suspended account"}] = read(ctx, going)
    end

    test "nobody can sort or search their way to what an update says", ctx do
      {:ok, _update} = write(ctx.huddl, ctx.owner)
      stranger = generate(user())

      assert {:ok, []} =
               HuddlUpdate
               |> Ash.Query.filter(contains(body, "See"))
               |> Ash.read(actor: stranger)
    end
  end

  describe "how many it went to" do
    test "everyone going who can be told, without the writer", ctx do
      for person <- [ctx.owner, generate(user()), generate(user())],
          do: Communities.rsvp_huddl!(ctx.huddl, actor: person)

      suspended = generate(user())
      Communities.rsvp_huddl!(ctx.huddl, actor: suspended)
      Ash.Seed.update!(suspended, %{suspended_at: DateTime.utc_now()})

      {:ok, update} = write(ctx.huddl, ctx.owner)
      assert Ash.Resource.get_metadata(update, :sent_to) == 2
    end
  end

  describe "removing" do
    test "any organizer can, and nobody else", ctx do
      {:ok, update} = write(ctx.huddl, ctx.owner)
      going = generate(user())
      Communities.rsvp_huddl!(ctx.huddl, actor: going)
      organizer = generate(user())
      add(ctx.group, organizer, :organizer)

      assert {:error, %Ash.Error.Forbidden{}} =
               Communities.remove_huddl_update(update, actor: going)

      assert :ok = Communities.remove_huddl_update(update, actor: organizer)
      assert updates() == []
    end

    test "doesn't let the page that sent it send it again", ctx do
      page = [actor: ctx.owner, private_arguments: %{submission: Ecto.UUID.generate()}]
      check_says("fine")
      update = Communities.send_huddl_update!(ctx.huddl.id, "See you there", page)
      Communities.remove_huddl_update!(update, actor: ctx.owner)

      assert {:error, %{errors: [%{field: :id}]}} =
               Communities.send_huddl_update(ctx.huddl.id, "See you there", page)

      assert updates() == []
    end

    test "takes the words out of the history too", ctx do
      {:ok, update} = write(ctx.huddl, ctx.owner)
      Communities.remove_huddl_update!(update, actor: ctx.owner)

      history =
        HuddlUpdate.Version
        |> Ash.Query.filter(version_source_id == ^update.id)
        |> Ash.read!(authorize?: false)

      assert Enum.map(history, & &1.version_action_name) |> Enum.sort() == [:remove, :send]
      refute inspect(history, limit: :infinity) =~ "See you there"
    end
  end

  describe "what the check makes of the words" do
    test "it's kept with words that went out", ctx do
      assert {:ok, %{check_said: :send, check_rule: nil}} = write(ctx.huddl, ctx.owner)

      check_says("unsure", "a threat", "See you there")
      assert {:error, _not_sent} = write(ctx.huddl, ctx.owner)

      assert {:ok, %{check_said: :ask, check_rule: "a threat"}} =
               write(ctx.huddl, ctx.owner, send_as_is: true)
    end

    test "asking for a threat to be sent as it is changes nothing", ctx do
      check_says("danger", "a threat", "See you there")

      assert %NotSent{reason: :held} = not_sent(write(ctx.huddl, ctx.owner, send_as_is: true))
      assert updates() == []

      assert [%{held_words: "See you there", held_as: "a threat", reporter_id: nil} = report] =
               Ash.read!(AccountReport, authorize?: false)

      assert report.reported_user_id == ctx.owner.id
      assert {report.source_type, report.source_id} == {:huddl, ctx.huddl.id}
    end

    test "the same words are held again once staff have handled them", ctx do
      check_says("danger", "a threat", "See you there")
      write(ctx.huddl, ctx.owner)
      [report] = Ash.read!(AccountReport, authorize?: false)
      Accounts.mark_report_handled!(report, actor: generate(user(role: :admin)))
      write(ctx.huddl, ctx.owner)

      assert [_, _] = Ash.read!(AccountReport, authorize?: false)
    end

    test "a report isn't reopened while a newer one holds the same words", ctx do
      admin = generate(user(role: :admin))
      check_says("danger", "a threat", "See you there")
      write(ctx.huddl, ctx.owner)
      [first] = Ash.read!(AccountReport, authorize?: false)
      first = Accounts.mark_report_handled!(first, actor: admin)
      write(ctx.huddl, ctx.owner)
      [second] = Accounts.words_still_held!(ctx.owner.id, "See you there", authorize?: false)

      assert {:error, _open_already} = Accounts.reopen_report(first, actor: admin)

      Accounts.mark_report_handled!(second, actor: admin)
      assert {:ok, %{handled_at: nil}} = Accounts.reopen_report(first, actor: admin)
    end

    test "nothing is read for someone who hasn't agreed", ctx do
      Accounts.withdraw_rules_check_agreement!(ctx.owner, actor: ctx.owner)

      # `ctx.owner` still says they agree, as an open page would.
      assert %NotSent{reason: :not_agreed} = not_sent(write(ctx.huddl, ctx.owner))
      refute_received :words_read
    end

    test "words held as a threat stay held, whatever a later reading makes of them", ctx do
      check_says("danger", "a threat", "See you there")
      write(ctx.huddl, ctx.owner)
      flush()
      check_says("fine")

      assert %NotSent{reason: :held, rule: "a threat"} = not_sent(write(ctx.huddl, ctx.owner))
      refute_received :words_read
      assert updates() == []
      assert [_one] = Ash.read!(AccountReport, authorize?: false)
    end

    test "words that are too long aren't read", ctx do
      assert {:error, _error} = write(ctx.huddl, ctx.owner, body: String.duplicate("a", 2001))
      refute_received :words_read
    end
  end

  describe "while the words are being read" do
    test "taking the agreement back stops the second reader and the update", ctx do
      check_says("breaks", "harassment", "See you there", fn -> take_back(ctx.owner) end)

      assert %NotSent{reason: :not_agreed} =
               not_sent(write(ctx.huddl, ctx.owner, send_as_is: true))

      assert_received :words_read
      refute_received :words_read
      assert updates() == []
    end

    test "taking the agreement back stops another try", ctx do
      check_unreachable(fn -> take_back(ctx.owner) end)

      assert %NotSent{reason: :not_agreed} = not_sent(write(ctx.huddl, ctx.owner))
      assert_received :words_read
      refute_received :words_read
    end

    test "taking the agreement back stops words that turn out to be fine", ctx do
      check_says("fine", nil, nil, fn -> take_back(ctx.owner) end)

      assert %NotSent{reason: :not_agreed} = not_sent(write(ctx.huddl, ctx.owner))
      assert updates() == []
    end

    test "suspending the organizer stops the second reader and the update", ctx do
      check_says("breaks", nil, nil, fn -> suspend(ctx.owner) end)

      assert {:error, %Ash.Error.Forbidden{}} = write(ctx.huddl, ctx.owner, send_as_is: true)
      assert_received :words_read
      refute_received :words_read
      assert updates() == []
    end

    test "suspending the organizer stops words that turn out to be fine", ctx do
      check_says("fine", nil, nil, fn -> suspend(ctx.owner) end)

      assert {:error, %Ash.Error.Forbidden{}} = write(ctx.huddl, ctx.owner)
      assert updates() == []
    end

    test "a threat is held even when its writer deletes their account", ctx do
      password = Bcrypt.hash_pwd_salt("Password123!")
      owner = Ash.Seed.update!(ctx.owner, %{hashed_password: password})

      # The second reader is asked only while the agreement stands, and the account
      # takes it along, so it goes while that one reads.
      check_says("danger", "a threat", "See you there", fn ->
        if Process.put(:read_once, true),
          do: Accounts.delete_account!(owner, "Password123!", actor: owner)
      end)

      assert %NotSent{reason: :held} = not_sent(write(ctx.huddl, ctx.owner))
      assert Accounts.get_user!(ctx.owner.id, authorize?: false).deleted_at

      assert [%{held_words: "See you there"} = report] =
               Ash.read!(AccountReport, authorize?: false)

      assert report.reported_user_id == ctx.owner.id

      # As with any open report, the address can't start over until staff are done.
      assert Mailbox.barred?(ctx.owner.email)
      Accounts.mark_report_handled!(report, actor: generate(user(role: :admin)))
      refute Mailbox.barred?(ctx.owner.email)
    end

    test "it's the inbox they had when they deleted it that's held", ctx do
      password = Bcrypt.hash_pwd_salt("Password123!")
      now_at = "olive-#{System.unique_integer([:positive])}@example.com"

      # Any change of address finishes, and the account goes, during the second reading.
      check_says("danger", "a threat", "See you there", fn ->
        if Process.put(:read_once, true) do
          owner = Ash.Seed.update!(ctx.owner, %{email: now_at, hashed_password: password})
          Accounts.delete_account!(owner, "Password123!", actor: owner)
          Mailbox.forget_released()
        end
      end)

      assert %NotSent{reason: :held} = not_sent(write(ctx.huddl, ctx.owner))
      assert Mailbox.barred?(now_at)
      refute Mailbox.barred?(ctx.owner.email)
    end

    test "nothing is held when the words of a deleted account turn out to be fine", ctx do
      password = Bcrypt.hash_pwd_salt("Password123!")
      owner = Ash.Seed.update!(ctx.owner, %{hashed_password: password})

      check_says("fine", nil, nil, fn ->
        Accounts.delete_account!(owner, "Password123!", actor: owner)
      end)

      assert {:error, _not_sent} = write(ctx.huddl, ctx.owner)
      refute Mailbox.barred?(ctx.owner.email)
      Mailbox.forget_released()
      assert %{held_inbox: nil} = Accounts.get_user!(ctx.owner.id, authorize?: false)
    end

    test "the one that goes out last comes first on the page", ctx do
      quicker = once(fn -> {:ok, _update} = write(ctx.huddl, ctx.owner, body: "Bring a coat") end)
      check_says("fine", nil, nil, quicker)
      {:ok, _update} = write(ctx.huddl, ctx.owner)

      assert ["See you there", "Bring a coat"] =
               for(update <- read(ctx, ctx.owner), do: update.body)
    end

    test "the same words can't be sent from another page or phone", ctx do
      again =
        once(fn ->
          assert %NotSent{reason: :being_checked} = not_sent(write(ctx.huddl, ctx.owner))
        end)

      check_says("danger", "a threat", "See you there", again)

      assert %NotSent{reason: :held} = not_sent(write(ctx.huddl, ctx.owner))
      assert updates() == []
    end

    test "other words, or someone else's, can be sent alongside", ctx do
      organizer = agreed(generate(user()))
      add(ctx.group, organizer, :organizer)

      alongside =
        once(fn ->
          assert {:ok, _update} = write(ctx.huddl, ctx.owner, body: "Bring a coat")
          assert {:ok, _update} = write(ctx.huddl, organizer)
        end)

      check_says("fine", nil, nil, alongside)

      assert {:ok, _update} = write(ctx.huddl, ctx.owner)
      assert [_, _, _] = updates()
    end

    # As when the server reading them was cut off before it could let go.
    test "words nobody is reading any more can be sent again", ctx do
      {:ok, reading} = start_reading(ctx.owner)
      assert %NotSent{reason: :being_checked} = not_sent(write(ctx.huddl, ctx.owner))

      Ash.Seed.update!(reading, %{until: DateTime.add(DateTime.utc_now(), -1)})
      assert {:ok, _update} = write(ctx.huddl, ctx.owner)
      assert Ash.read!(WordsBeingRead, authorize?: false) == []
    end

    test "the same words held meanwhile aren't sent, or held twice", ctx do
      held = %{
        reported_user_id: ctx.owner.id,
        held_words: "See you there",
        held_as: "a threat",
        source_type: :huddl,
        source_id: ctx.huddl.id
      }

      for says <- ["fine", "danger"] do
        Ash.bulk_destroy!(AccountReport, :forget, %{}, authorize?: false)
        check_says(says, nil, nil, once(fn -> Accounts.hold_words!(held, authorize?: false) end))

        assert %NotSent{reason: :held} = not_sent(write(ctx.huddl, ctx.owner))
        assert updates() == []
        assert [_one] = Ash.read!(AccountReport, authorize?: false)
      end
    end

    defp start_reading(person),
      do: Accounts.start_reading(person.id, Vault.fingerprint("See you there"), authorize?: false)

    defp take_back(person), do: Accounts.withdraw_rules_check_agreement!(person, actor: person)

    defp suspend(person),
      do: Accounts.suspend_user!(person, "Spam", actor: generate(user(role: :admin)))
  end

  defp write(huddl, person, opts \\ []) do
    {body, opts} = Keyword.pop(opts, :body, "See you there")
    Communities.send_huddl_update(huddl.id, body, Map.new(opts), actor: person)
  end

  defp not_sent({:error, %{errors: errors}}), do: Enum.find(errors, &is_struct(&1, NotSent))

  defp read(ctx, person),
    do: Communities.list_huddl_updates!(ctx.huddl.id, actor: person, load: [:author_name])

  defp updates, do: Ash.read!(HuddlUpdate, authorize?: false)

  defp add(group, person, role),
    do:
      generate(
        group_member(
          group_id: group.id,
          user_id: person.id,
          role: role,
          actor: group_owner(group)
        )
      )

  defp group_owner(group), do: Accounts.get_user!(group.owner_id, authorize?: false)

  defp viewing(person) do
    viewing = Huddlz.Admin.start_impersonation!(person.id, actor: generate(user(role: :admin)))
    Ash.Resource.put_metadata(person, :impersonation, viewing)
  end

  defp flush do
    receive do
      :words_read -> flush()
    after
      0 -> :ok
    end
  end
end
