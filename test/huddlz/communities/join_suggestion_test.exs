defmodule Huddlz.Communities.JoinSuggestionTest do
  @moduledoc """
  The rules behind the join suggestion that the outer scenarios in
  `test/features/drop_in_emails.feature` cannot reach: what "once per group"
  means when two huddlz come due together, and who is never considered.
  """

  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  @moduletag :join_suggestion

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker

  setup do
    owner = generate(user(role: :user))
    person = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
    %{owner: owner, person: person, group: group}
  end

  defp ended_with_rsvp(%{group: group, owner: owner, person: person}, attrs \\ []) do
    huddl =
      generate(
        past_huddl(
          [
            group_id: group.id,
            creator_id: owner.id,
            is_private: false,
            lifecycle_state: :published
          ] ++ attrs
        )
      )

    HuddlAttendee
    |> Ash.Changeset.for_create(:rsvp, %{huddl_id: huddl.id, user_id: person.id})
    |> Ash.create!(authorize?: false)

    huddl
  end

  defp suggestions_for(person) do
    all_enqueued(worker: DeliverWorker)
    |> Enum.filter(
      &(&1.args["user_id"] == person.id and &1.args["trigger"] == "group_join_suggestion")
    )
  end

  describe "due_for_join_suggestions" do
    test "is a huddl that ended a day ago, once", context do
      due = ended_with_rsvp(context)
      fresh = ended_with_rsvp(context)

      Ash.Seed.update!(fresh, %{
        starts_at: DateTime.add(DateTime.utc_now(), -2, :hour),
        ends_at: DateTime.add(DateTime.utc_now(), -1, :hour)
      })

      assert [found] = Communities.huddlz_due_for_join_suggestions!(authorize?: false)
      assert found.id == due.id

      Communities.suggest_joining!(due, authorize?: false)
      assert [] = Communities.huddlz_due_for_join_suggestions!(authorize?: false)
    end
  end

  describe "suggest_joining" do
    test "two huddlz of one group coming due together suggest once",
         %{person: person} = context do
      first = ended_with_rsvp(context)
      second = ended_with_rsvp(context)

      Communities.suggest_joining!(first, authorize?: false)
      Communities.suggest_joining!(second, authorize?: false)

      assert [_one] = suggestions_for(person)
      assert {:ok, %{total_count: 1}} = notifications(person)
    end

    test "records the suggestion on the person's reminder for the group",
         %{person: person, group: group} = context do
      context |> ended_with_rsvp() |> Communities.suggest_joining!(authorize?: false)

      assert {:ok, %{emailed_at: %DateTime{}, suppressed?: false}} =
               Communities.get_drop_in_reminder(group.id, actor: person)
    end

    test "a suspended person is passed over and keeps their one suggestion",
         %{person: person, group: group} = context do
      huddl = ended_with_rsvp(context)
      Ash.Seed.update!(person, %{suspended_at: DateTime.utc_now()})

      Communities.suggest_joining!(huddl, authorize?: false)

      assert [] = suggestions_for(person)

      assert {:ok, nil} =
               Communities.get_drop_in_reminder(group.id, actor: person, not_found_error?: false)
    end

    test "a private group's drop-ins are not suggested to", %{person: person} = context do
      huddl = ended_with_rsvp(context)
      Ash.Seed.update!(context.group, %{is_public: false})

      Communities.suggest_joining!(huddl, authorize?: false)

      assert [] = suggestions_for(person)
    end

    test "an archived group's drop-ins are not suggested to",
         %{person: person, owner: owner} = context do
      huddl = ended_with_rsvp(context)
      Communities.archive_group!(context.group, actor: owner)

      Communities.suggest_joining!(huddl, authorize?: false)

      assert [] = suggestions_for(person)
    end
  end

  describe "mark_emailed" do
    test "never reopens a dismissed reminder", %{person: person, group: group} do
      Communities.dismiss_join_suggestion!(group.id, actor: person)

      assert {:error, _stale} =
               Communities.mark_join_suggestion_emailed(
                 %{group_id: group.id, user_id: person.id},
                 authorize?: false
               )
    end

    test "is refused to any actor", %{person: person, group: group} do
      assert {:error, %Ash.Error.Forbidden{}} =
               Communities.mark_join_suggestion_emailed(
                 %{group_id: group.id, user_id: person.id},
                 actor: person
               )
    end
  end

  describe "queued delivery" do
    for change <- [:dismissed, :joined, :left, :removed, :private, :archived] do
      test "does not send after #{change}", %{person: person} = context do
        context |> ended_with_rsvp() |> Communities.suggest_joining!(authorize?: false)
        [job] = suggestions_for(person)

        change_eligibility(unquote(change), context)

        assert :ok = perform_job(DeliverWorker, job.args)
        refute_received {:email, %{subject: "Hear about " <> _}}
      end
    end
  end

  test "a delivery that cannot look the huddl up fails so it is retried, rather than being skipped",
       %{person: person, group: group} do
    assert_raise Ash.Error.Invalid, fn ->
      Huddlz.Notifications.deliver_now(person, :group_join_suggestion, %{
        "group_id" => group.id,
        "huddl_id" => "not-an-id"
      })
    end
  end

  defp change_eligibility(:dismissed, %{group: group, person: person}) do
    Communities.dismiss_join_suggestion!(group.id, actor: person)
  end

  defp change_eligibility(:joined, %{group: group, person: person}) do
    Communities.join_group!(group.id, actor: person)
  end

  defp change_eligibility(:left, %{group: group, person: person}) do
    group.id
    |> Communities.join_group!(actor: person)
    |> Communities.leave_group!(actor: person)
  end

  defp change_eligibility(:removed, %{group: group, person: person, owner: owner}) do
    membership = Communities.join_group!(group.id, actor: person)
    Communities.remove_member!(membership, group.id, person.id, actor: owner)
  end

  defp change_eligibility(:private, %{group: group, owner: owner}) do
    group
    |> Ash.Changeset.for_update(:update_details, %{is_public: false}, actor: owner)
    |> Ash.update!()
  end

  defp change_eligibility(:archived, %{group: group, owner: owner}) do
    Communities.archive_group!(group, actor: owner)
  end

  defp notifications(person) do
    Notifications.list_for_user(actor: person, page: [count: true])
    |> case do
      {:ok, page} ->
        {:ok, %{total_count: Enum.count(page.results, &(&1.trigger == "group_join_suggestion"))}}

      error ->
        error
    end
  end
end
