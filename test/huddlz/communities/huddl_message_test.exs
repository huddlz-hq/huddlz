defmodule Huddlz.Communities.HuddlMessageTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator
  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport
  alias Huddlz.Communities
  alias Huddlz.Communities.{HuddlMessage, HuddlMessageReport}
  alias Huddlz.Notifications
  alias Huddlz.RulesCheck.NotSent

  require Ash.Query

  setup do
    owner = agreed(generate(user(display_name: "Olive Owner")))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    check_says("fine")
    %{owner: owner, group: group, huddl: huddl, sam: agreed(generate(user()))}
  end

  describe "who can read and write" do
    test "anyone signed in with a confirmed address, on a huddl anyone can open", ctx do
      assert {:ok, message} = write(ctx.huddl, ctx.sam)
      assert [%{id: id}] = read(ctx.huddl, ctx.owner)
      assert id == message.id
      assert read(ctx.huddl, nil) == []

      unconfirmed = generate(user(confirmed_at: nil))
      assert [_message] = read(ctx.huddl, unconfirmed)
      flush()
      for person <- [unconfirmed, nil], do: assert(refused?(write(ctx.huddl, person)))
      refute_received :words_read
    end

    test "only the group's people, on a members-only huddl", ctx do
      member = agreed(generate(user()))
      add(ctx.group, member, :member)
      Ash.Seed.update!(ctx.huddl, %{is_private: true})
      admin = agreed(generate(user(role: :admin)))

      assert {:ok, _message} = write(ctx.huddl, member)
      assert [_message] = read(ctx.huddl, ctx.owner)

      for person <- [ctx.sam, admin] do
        assert refused?(write(ctx.huddl, person))
        assert read(ctx.huddl, person) == []
      end
    end

    test "not staff who are looking at huddlz as someone else", ctx do
      assert refused?(write(ctx.huddl, viewing(ctx.sam)))
      refute_received :words_read
    end

    test "not someone the huddl closes to while their words are being read", ctx do
      check_says("fine", nil, nil, fn -> Ash.Seed.update!(ctx.huddl, %{is_private: true}) end)

      assert refused?(write(ctx.huddl, ctx.sam))
      assert_received :words_read
      assert messages() == []
    end
  end

  describe "which huddlz take messages" do
    test "not a draft, one that's cancelled, or one in an archived group", ctx do
      new = [group_id: ctx.group.id, creator_id: ctx.owner.id, actor: ctx.owner]
      draft = generate(huddl([draft: true] ++ new))
      cancelled = generate(huddl(new))
      Communities.cancel_huddl!(cancelled, nil, actor: ctx.owner)

      assert {:error, error} = write(draft, ctx.owner)
      assert Exception.message(error) =~ "Publish this huddl"
      assert {:error, error} = write(cancelled, ctx.owner)
      assert Exception.message(error) =~ "This huddl was cancelled."

      Ash.Seed.update!(ctx.group, %{archived_at: DateTime.utc_now()})
      assert {:error, _error} = write(ctx.huddl, ctx.owner)
      assert messages() == []
    end
  end

  describe "what the check makes of the words" do
    test "a threat is held for staff", ctx do
      check_says("danger", "a threat", "See you there")

      assert {:error, %{errors: errors}} = write(ctx.huddl, ctx.sam)
      assert %NotSent{reason: :held} = Enum.find(errors, &is_struct(&1, NotSent))
      assert messages() == []

      assert [%{held_words: "See you there"} = report] =
               Ash.read!(AccountReport, authorize?: false)

      assert {report.source_type, report.source_id} == {:huddl, ctx.huddl.id}
    end
  end

  describe "removing" do
    test "its writer and any organizer can, and nobody else", ctx do
      organizer = generate(user())
      add(ctx.group, organizer, :organizer)
      {:ok, mine} = write(ctx.huddl, ctx.sam)
      {:ok, theirs} = write(ctx.huddl, ctx.owner)

      assert refused?(Communities.remove_huddl_message(theirs, actor: ctx.sam))
      assert :ok = Communities.remove_huddl_message(mine, actor: ctx.sam)
      assert :ok = Communities.remove_huddl_message(theirs, actor: organizer)
      assert messages() == []
    end

    test "goes through the action people have, never the one for deleted accounts", ctx do
      {:ok, message} = write(ctx.huddl, ctx.sam)

      for actor <- [ctx.sam, ctx.owner, generate(user(role: :admin)), nil] do
        refute Ash.can?({message, :destroy}, actor)
      end
    end

    test "takes the words out of the history too", ctx do
      {:ok, message} = write(ctx.huddl, ctx.sam)
      Communities.remove_huddl_message!(message, actor: ctx.owner)

      history =
        HuddlMessage.Version
        |> Ash.Query.filter(version_source_id == ^message.id)
        |> Ash.read!(authorize?: false)

      assert Enum.map(history, & &1.version_action_name) |> Enum.sort() == [:remove, :send]
      refute inspect(history, limit: :infinity) =~ "See you there"
    end
  end

  describe "reporting" do
    test "organizers hear about a message once, and see everything it was reported as", ctx do
      {:ok, message} = write(ctx.huddl, ctx.sam)
      [first, second, third] = for _ <- 1..3, do: generate(user())

      assert {:ok, _report} = report(message, first)
      assert {:ok, _report} = report(message, second, :harassment)
      assert {:ok, _report} = report(message, third, :harassment)
      assert {:error, _already} = report(message, first, :threat)
      assert [_told] = told(ctx.owner, "message_reported")
      assert [%{reported_as: reasons}] = read(ctx.huddl, ctx.owner)
      assert Enum.sort(reasons) == [:harassment, :other]
    end

    test "is for people who can read it, and not its writer", ctx do
      {:ok, message} = write(ctx.huddl, ctx.sam)
      reader = generate(user())

      assert refused?(report(message, ctx.sam))
      Ash.Seed.update!(ctx.huddl, %{is_private: true})
      for person <- [reader, nil], do: assert(refused?(report(message, person)))
      assert Ash.read!(HuddlMessageReport, authorize?: false) == []
    end

    test "says who reported it to nobody", ctx do
      {:ok, message} = write(ctx.huddl, ctx.sam)
      {:ok, _report} = report(message, generate(user()))

      assert Ash.read!(HuddlMessageReport, actor: ctx.owner) == []
      assert [%{reported_as: [:other]}] = read(ctx.huddl, ctx.owner)
      assert [%{reported_as: [], reported_by_me: false}] = read(ctx.huddl, ctx.sam)
    end

    test "about an organizer stays with staff, in a members-only huddl and after they step down",
         ctx do
      [organizer, reader] = for _ <- 1..2, do: agreed(generate(user()))
      organizing = add(ctx.group, organizer, :organizer)
      for person <- [ctx.sam, reader], do: add(ctx.group, person, :member)
      Ash.Seed.update!(ctx.huddl, %{is_private: true})
      {:ok, message} = write(ctx.huddl, organizer)

      {:ok, _report} = report(message, ctx.sam, :harassment)
      assert [%{reported_user_id: id}] = Ash.read!(AccountReport, authorize?: false)
      assert id == organizer.id

      Communities.change_member_role!(organizing, :member, actor: ctx.owner)
      assert [%{reported_as: []}] = read(ctx.huddl, ctx.owner)
      assert told(ctx.owner, "message_reported") == []

      {:ok, _report} = report(message, reader, :other)
      assert [%{reported_as: [:other]}] = read(ctx.huddl, ctx.owner)
      assert [_told] = told(ctx.owner, "message_reported")
    end

    test "gives staff as many of the words as a report holds", ctx do
      long = String.duplicate("a", 1000)

      message =
        Ash.Seed.seed!(HuddlMessage, %{huddl_id: ctx.huddl.id, author_id: ctx.sam.id, body: long})

      assert {:ok, _report} = report(message, generate(user()), :spam)

      assert [%{details: "They wrote in the chat: aaa" <> _} = report] =
               Ash.read!(AccountReport, authorize?: false)

      assert String.length(report.details) == 1000
    end

    test "to staff counts even when they already have a report from the same person", ctx do
      reader = generate(user())
      {:ok, first} = write(ctx.huddl, ctx.sam)
      {:ok, second} = write(ctx.huddl, ctx.sam)

      assert {:ok, _report} = report(first, reader, :spam)
      assert {:ok, _report} = report(second, reader, :spam)
      assert [_one] = Ash.read!(AccountReport, authorize?: false)
      assert [%{reported_by_me: true}, %{reported_by_me: true}] = read(ctx.huddl, reader)
    end

    test "an organizer met in a chat can be reported to staff",
         ctx do
      organizer = agreed(generate(user()))
      add(ctx.group, organizer, :organizer)
      report = %{reported_user_id: organizer.id, reason: :other}

      assert refused?(Accounts.report_account(report, actor: ctx.sam))
      {:ok, _message} = write(ctx.huddl, organizer)
      assert {:ok, _report} = Accounts.report_account(report, actor: ctx.sam)
    end
  end

  describe "when several people report a writer" do
    test "their messages come and go for everyone, visitors' count included", ctx do
      {:ok, message} = write(ctx.huddl, ctx.sam)
      {:ok, _message} = write(ctx.huddl, ctx.owner)
      [first, second, third] = for _ <- 1..3, do: generate(user())

      # The same person again, and what the rules check held, make nobody new.
      for reason <- [:spam, :threat, :threat], do: report_writer(ctx.sam, first, reason)
      report_writer(ctx.sam, second)

      Accounts.hold_words!(%{reported_user_id: ctx.sam.id, held_words: "Hm"}, authorize?: false)
      assert {2, 2} = seen(ctx)

      report = report_writer(ctx.sam, third)
      assert {1, 1} = seen(ctx)
      assert {:error, _hidden} = Communities.get_huddl_message(message.id, actor: first)
      assert refused?(write(ctx.huddl, ctx.sam))

      Ash.Seed.update!(report, %{expires_at: DateTime.utc_now()})
      assert {2, 2} = seen(ctx)
      assert {:ok, _message} = write(ctx.huddl, ctx.sam)
    end

    test "what's being read when it happens doesn't go out", ctx do
      {:ok, _message} = write(ctx.huddl, ctx.sam)
      for _ <- 1..2, do: report_writer(ctx.sam, generate(user()))
      check_says("fine", nil, nil, fn -> report_writer(ctx.sam, generate(user())) end)

      assert refused?(write(ctx.huddl, ctx.sam))
      assert [_only_the_first] = messages()
    end

    defp report_writer(writer, reporter, reason \\ :spam),
      do:
        Accounts.report_account!(%{reported_user_id: writer.id, reason: reason}, actor: reporter)

    # What someone reading sees, and what a visitor is told.
    defp seen(%{huddl: huddl, sam: sam}) do
      %{message_count: count} = Ash.load!(huddl, :message_count, authorize?: false)
      {length(read(huddl, sam)), count}
    end
  end

  describe "who hears about new messages" do
    test "not a writer the huddl has closed to", ctx do
      {:ok, _message} = write(ctx.huddl, ctx.sam)
      Ash.Seed.update!(ctx.huddl, %{is_private: true})
      {:ok, _message} = write(ctx.huddl, ctx.owner)

      assert told(ctx.sam, "chat_messages") == []
    end

    test "once for each huddl", ctx do
      other =
        generate(huddl(group_id: ctx.group.id, creator_id: ctx.owner.id, actor: ctx.owner))

      for huddl <- [ctx.huddl, ctx.huddl, other], do: {:ok, _message} = write(huddl, ctx.sam)
      assert [_, _] = told(ctx.owner, "chat_messages")

      Notifications.mark_seen(ctx.owner, :chat_messages, other.id)
      assert [%{payload: %{"huddl_id" => id}}] = told(ctx.owner, "chat_messages")
      assert id == ctx.huddl.id
    end
  end

  defp write(huddl, person, opts \\ %{}),
    do: Communities.send_huddl_message(huddl.id, "See you there", opts, actor: person)

  defp report(message, person, reason \\ :other),
    do: Communities.report_huddl_message(message.id, reason, actor: person)

  defp read(huddl, person) do
    Communities.list_huddl_messages!(huddl.id,
      actor: person,
      load: [:author, :reported_as, :reported_by_me]
    )
  end

  defp messages, do: Ash.read!(HuddlMessage, authorize?: false)

  defp told(person, trigger) do
    Notifications.list_for_user!(
      actor: person,
      query: [filter: [trigger: trigger, read_at: [is_nil: true]]]
    )
  end

  defp refused?(result), do: match?({:error, %Ash.Error.Forbidden{}}, result)

  defp add(group, person, role) do
    owner = Accounts.get_user!(group.owner_id, authorize?: false)
    generate(group_member(group_id: group.id, user_id: person.id, role: role, actor: owner))
  end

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
