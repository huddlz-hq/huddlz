defmodule Huddlz.Accounts.AccountReportTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport
  alias Huddlz.Accounts.AccountReport.ForgetHeldWords
  alias Huddlz.Communities.{GroupMember, HuddlAttendee}

  require Ash.Query

  setup do
    admin = generate(user(role: :admin))
    owner = generate(user())
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    reporter = generate(user())
    reported = generate(user())
    join!(group, reporter)
    join!(group, reported)
    %{admin: admin, owner: owner, group: group, reporter: reporter, reported: reported}
  end

  describe "words the rules check held" do
    test "only administrators can read them, and nobody can put them there", ctx do
      report = hold(ctx.reported, "I know where you park")

      assert {:ok, %{held_words: "I know where you park"}} =
               Accounts.get_account_report(report.id, actor: ctx.admin)

      for person <- [ctx.reported, ctx.reporter, ctx.owner, nil] do
        assert {:error, _refused} = Accounts.get_account_report(report.id, actor: person)
      end

      for person <- [ctx.reported, ctx.admin] do
        for action <- [:hold_words, :forget],
            do: refute(Ash.can?({AccountReport, action}, person))

        words = "I know where you park"
        assert Accounts.words_still_held!(ctx.reported.id, words, actor: person) == []
      end

      assert Accounts.list_administrators!(actor: ctx.reported) == []
    end

    test "every administrator is told, except the suspended", ctx do
      suspended = generate(user(role: :admin, suspended_at: DateTime.utc_now()))
      hold(ctx.reported, "I know where you park")
      Oban.drain_queue(queue: :notifications)

      told = fn person ->
        for %{trigger: "words_held"} = notice <-
              Huddlz.Notifications.list_for_user!(actor: person, page: false),
            do: notice.description
      end

      assert told.(ctx.admin) == ["They read as a threat, and weren't sent."]
      assert told.(suspended) == []
      assert told.(ctx.owner) == []
    end

    test "someone who isn't an administrator any more hears nothing of it", ctx do
      hold(ctx.reported, "I know where you park")
      Oban.drain_queue(queue: :notifications)
      former = Ash.Seed.update!(ctx.admin, %{role: :user})

      assert [%{title: "For huddlz staff", description: nil, source_url: nil, payload: %{}}] =
               Huddlz.Notifications.list_for_user!(actor: former, page: false)

      payload = %{"report_id" => Ecto.UUID.generate(), "held_as" => "a threat"}
      assert :skipped = Huddlz.Notifications.deliver_now(former, :words_held, payload)
      assert :skipped = Huddlz.Notifications.push_message(former, :words_held, payload)
    end

    test "only administrators see the alert among their phone settings", ctx do
      staff? = fn person ->
        settings = Huddlz.Notifications.get_push_settings!(actor: person)
        Enum.any?(settings.always_sent, &(&1.key == "words_held"))
      end

      assert staff?.(ctx.admin)
      refute staff?.(ctx.reported)
    end

    test "they're deleted once the report has expired, and other reports are not", ctx do
      expired = hold(ctx.reported, "I know where you park")
      kept = hold(ctx.reported, "I know where you live")
      {:ok, member_report} = report(ctx.reporter, ctx.reported, reason: :spam)

      for report <- [expired, member_report],
          do: Ash.Seed.update!(report, %{expires_at: DateTime.add(DateTime.utc_now(), -1)})

      assert :ok = ForgetHeldWords.perform(%Oban.Job{})

      left = AccountReport |> Ash.read!(authorize?: false) |> Enum.map(& &1.id)
      assert Enum.sort(left) == Enum.sort([kept.id, member_report.id])
    end

    defp hold(person, words) do
      Accounts.hold_words!(
        %{reported_user_id: person.id, held_words: words, held_as: "a threat"},
        authorize?: false
      )
    end
  end

  describe "report" do
    test "records reason, details and a two-year expiry", ctx do
      {:ok, report} = report(ctx.reporter, ctx.reported, reason: :spam, details: "Coin listings")

      assert report.reason == :spam
      assert report.details == "Coin listings"
      assert report.reporter_id == ctx.reporter.id
      assert report.handled_at == nil
      assert_in_delta DateTime.diff(report.expires_at, DateTime.utc_now(), :day), 730, 2
    end

    test "public organizers can be reported without sharing a group or RSVP", ctx do
      outsider = generate(user())

      generate(
        huddl(
          group_id: ctx.group.id,
          creator_id: ctx.owner.id,
          is_private: false,
          actor: ctx.owner
        )
      )

      assert {:ok, _} = report(outsider, ctx.owner, reason: :spam)

      assert {:error, %Ash.Error.Forbidden{}} =
               report(Ash.Seed.update!(outsider, %{confirmed_at: nil}), ctx.owner, reason: :spam)
    end

    test "a private huddl does not make its organizer reportable to outsiders", ctx do
      outsider = generate(user())

      generate(
        huddl(
          group_id: ctx.group.id,
          creator_id: ctx.owner.id,
          is_private: true,
          actor: ctx.owner
        )
      )

      assert {:error, %Ash.Error.Forbidden{}} = report(outsider, ctx.owner, reason: :spam)
    end

    test "needs a reason", ctx do
      assert {:error, %Ash.Error.Invalid{errors: errors}} = report(ctx.reporter, ctx.reported)
      assert Enum.any?(errors, &(&1.field == :reason))
    end

    test "sending again while a report is open changes nothing", ctx do
      {:ok, first} = report(ctx.reporter, ctx.reported, reason: :spam, details: "first")
      {:ok, again} = report(ctx.reporter, ctx.reported, reason: :other, details: "second")

      assert again.id == first.id
      assert again.reason == :spam
      assert again.details == "first"
      assert [_one] = reports_about(ctx.reported)
    end

    test "a handled report leaves room for a new one", ctx do
      {:ok, first} = report(ctx.reporter, ctx.reported, reason: :spam)
      {:ok, _handled} = Accounts.mark_report_handled(first, actor: ctx.admin)
      {:ok, second} = report(ctx.reporter, ctx.reported, reason: :other)

      refute second.id == first.id
      assert [_, _] = reports_about(ctx.reported)
    end

    test "an expired open report is replaced rather than duplicated", ctx do
      {:ok, old} = report(ctx.reporter, ctx.reported, reason: :spam, details: "old")
      long_ago = DateTime.shift(DateTime.utc_now(), year: -3)

      Ash.Seed.update!(old, %{
        inserted_at: long_ago,
        expires_at: DateTime.shift(long_ago, year: 2)
      })

      {:ok, fresh} = report(ctx.reporter, ctx.reported, reason: :other, details: "new")

      assert fresh.id == old.id
      assert fresh.reason == :other
      assert fresh.details == "new"
      assert DateTime.after?(fresh.expires_at, DateTime.utc_now())
      assert [%{id: id}] = Accounts.list_account_reports!(false, actor: ctx.admin)
      assert id == old.id
    end

    test "is for confirmed members only", ctx do
      unconfirmed = Ash.Seed.update!(ctx.reporter, %{confirmed_at: nil})

      assert {:error, %Ash.Error.Forbidden{}} =
               report(unconfirmed, ctx.reported, reason: :spam)
    end

    test "is refused for accounts the reporter cannot already see", ctx do
      stranger = generate(user())
      assert {:error, %Ash.Error.Forbidden{}} = report(stranger, ctx.reported, reason: :spam)
      assert {:error, %Ash.Error.Forbidden{}} = report(ctx.reporter, stranger, reason: :spam)
    end

    test "is refused for oneself", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               report(ctx.reporter, ctx.reporter, reason: :spam)
    end

    test "reaches someone met on a who's going list", ctx do
      going = generate(user())
      host = generate(user())
      huddl = generate(huddl(group_id: ctx.group.id, creator_id: ctx.owner.id, actor: ctx.owner))
      rsvp!(huddl, going)
      rsvp!(huddl, host)

      assert {:ok, _report} = report(going, host, reason: :other)
      assert {:ok, _report} = report(going, ctx.owner, reason: :other)
    end
  end

  describe "queue" do
    test "account filtering and counts share the queue's handling and expiry rules", ctx do
      {:ok, first} = report(ctx.reporter, ctx.reported, reason: :spam)
      {:ok, second} = report(ctx.owner, ctx.reported, reason: :other)
      {:ok, unrelated} = report(ctx.reporter, ctx.owner, reason: :spam)

      assert Accounts.count_account_reports!(false, actor: ctx.admin) == 3

      assert Accounts.count_account_reports!(false, %{reported_user_id: ctx.reported.id},
               actor: ctx.admin
             ) == 2

      assert Accounts.count_account_reports!(true, %{reported_user_id: ctx.reported.id},
               actor: ctx.admin
             ) == 0

      reports =
        Accounts.list_account_reports!(false, %{reported_user_id: ctx.reported.id},
          actor: ctx.admin
        )

      assert Enum.map(reports, & &1.id) == [second.id, first.id]

      Ash.Seed.update!(unrelated, %{expires_at: DateTime.add(DateTime.utc_now(), -1, :day)})
      Accounts.mark_report_handled!(first, actor: ctx.admin)

      assert Accounts.count_account_reports!(false, actor: ctx.admin) == 1
      assert Accounts.count_account_reports!(true, actor: ctx.admin) == 1

      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.count_account_reports(false, actor: ctx.reporter)
    end

    test "source names follow the reader's current group permissions", ctx do
      private = generate(group(owner_id: ctx.owner.id, is_public: false, actor: ctx.owner))
      join!(private, ctx.reporter)
      join!(private, ctx.reported)

      {:ok, _report} =
        report(ctx.reporter, ctx.reported,
          reason: :spam,
          source_type: :group,
          source_id: private.id
        )

      assert [%{source: nil}] =
               Accounts.list_account_reports!(false, actor: ctx.admin, load: [:source])

      join!(private, ctx.admin)

      assert [%{source: %{kind: :group, name: name, group_slug: slug}}] =
               Accounts.list_account_reports!(false, actor: ctx.admin, load: [:source])

      assert {name, slug} == {private.name, private.slug}
    end

    test "a cancelled huddl is an unavailable report source when the reviewer loses group access",
         ctx do
      huddl = generate(huddl(group_id: ctx.group.id, actor: ctx.owner))
      Huddlz.Communities.rsvp_huddl!(huddl, actor: ctx.admin)

      {:ok, _report} =
        report(ctx.reporter, ctx.reported,
          reason: :spam,
          source_type: :huddl,
          source_id: huddl.id
        )

      Huddlz.Communities.cancel_huddl!(huddl, nil, actor: ctx.owner)

      ctx.group
      |> Ash.Changeset.for_update(:update_details, %{is_public: false}, actor: ctx.owner)
      |> Ash.update!()

      assert [%{source: nil}] =
               Accounts.list_account_reports!(false, actor: ctx.admin, load: [:source])
    end

    test "administrators read open and handled reports, newest first", ctx do
      other = generate(user())
      join!(ctx.group, other)
      {:ok, first} = report(ctx.reporter, ctx.reported, reason: :spam)
      {:ok, second} = report(other, ctx.reported, reason: :other)

      assert [%{id: second_id}, %{id: first_id}] =
               Accounts.list_account_reports!(false, actor: ctx.admin)

      assert {second_id, first_id} == {second.id, first.id}
      assert [] = Accounts.list_account_reports!(true, actor: ctx.admin)

      {:ok, handled} = Accounts.mark_report_handled(first, actor: ctx.admin)
      assert handled.handled_by_id == ctx.admin.id
      assert [%{id: ^second_id}] = Accounts.list_account_reports!(false, actor: ctx.admin)
      assert [%{id: ^first_id}] = Accounts.list_account_reports!(true, actor: ctx.admin)
    end

    test "is closed to everyone else, reporter and reported included", ctx do
      {:ok, report} = report(ctx.reporter, ctx.reported, reason: :spam)

      for actor <- [ctx.reporter, ctx.reported, ctx.owner] do
        assert {:ok, []} = Accounts.list_account_reports(false, actor: actor)
        assert {:error, _not_found} = Ash.get(AccountReport, report.id, actor: actor)

        assert {:error, %Ash.Error.Forbidden{}} =
                 Accounts.mark_report_handled(report, actor: actor)
      end
    end

    test "reopening clears handling without changing the original report or expiry", ctx do
      {:ok, original} = report(ctx.reporter, ctx.reported, reason: :spam)
      handled = Accounts.mark_report_handled!(original, actor: ctx.admin)
      reopened = Accounts.reopen_report!(handled, actor: ctx.admin)
      assert reopened.handled_at == nil
      assert reopened.handled_by_id == nil
      assert reopened.expires_at == original.expires_at
      assert reopened.inserted_at == original.inserted_at
      assert {:error, _} = Accounts.reopen_report(reopened, actor: ctx.admin)
    end

    test "only staff reopen reports and expired reports remain closed", ctx do
      {:ok, original} = report(ctx.reporter, ctx.reported, reason: :spam)
      handled = Accounts.mark_report_handled!(original, actor: ctx.admin)

      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.reopen_report(handled, actor: ctx.reporter)

      expired =
        Ash.Seed.update!(handled, %{expires_at: DateTime.add(DateTime.utc_now(), -1, :day)})

      assert {:error, _} = Accounts.reopen_report(expired, actor: ctx.admin)
    end

    test "reopening cannot duplicate a newer open report by the same member", ctx do
      {:ok, original} = report(ctx.reporter, ctx.reported, reason: :spam)
      handled = Accounts.mark_report_handled!(original, actor: ctx.admin)
      {:ok, newer} = report(ctx.reporter, ctx.reported, reason: :other)
      assert {:error, _} = Accounts.reopen_report(handled, actor: ctx.admin)
      assert [%{id: id}] = Accounts.list_account_reports!(false, actor: ctx.admin)
      assert id == newer.id
      assert Accounts.get_account_report!(handled.id, actor: ctx.admin).handled_at != nil
    end

    test "marks a report handled once", ctx do
      {:ok, report} = report(ctx.reporter, ctx.reported, reason: :spam)
      {:ok, handled} = Accounts.mark_report_handled(report, actor: ctx.admin)

      assert {:error, %Ash.Error.Invalid{}} =
               Accounts.mark_report_handled(handled, actor: ctx.admin)
    end

    test "suspending the account leaves its reports open", ctx do
      {:ok, report} = report(ctx.reporter, ctx.reported, reason: :spam)
      {:ok, _suspended} = Accounts.suspend_user(ctx.reported, "Spam", actor: ctx.admin)

      assert [%{id: id, reported_user: %{open_report_count: 1}}] =
               Accounts.list_account_reports!(false,
                 actor: ctx.admin,
                 load: [reported_user: [:open_report_count]]
               )

      assert id == report.id
    end
  end

  defp report(reporter, reported, attrs \\ []) do
    Accounts.report_account(
      Map.merge(%{reported_user_id: reported.id}, Map.new(attrs)),
      actor: reporter
    )
  end

  defp reports_about(user) do
    AccountReport
    |> Ash.Query.filter(reported_user_id == ^user.id)
    |> Ash.read!(authorize?: false)
  end

  defp join!(group, user) do
    Ash.Seed.seed!(GroupMember, %{group_id: group.id, user_id: user.id, role: :member})
  end

  defp rsvp!(huddl, user) do
    HuddlAttendee
    |> Ash.Changeset.for_create(:rsvp, %{huddl_id: huddl.id, user_id: user.id})
    |> Ash.create!(authorize?: false)
  end
end
