defmodule Huddlz.Communities.JoinSuggestionFailureTest do
  use Huddlz.DataCase, async: false
  use Oban.Testing, repo: Huddlz.Repo

  @moduletag :join_suggestion_failure

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker

  defmodule FailingQueue do
    @behaviour Huddlz.Notifications.Queue

    @impl true
    def enqueue(_args), do: {:error, :queue_unavailable}
  end

  test "a queue outage preserves the suggestion for a later successful attempt" do
    queue = Application.fetch_env!(:huddlz, :notification_queue)
    on_exit(fn -> Application.put_env(:huddlz, :notification_queue, queue) end)

    owner = generate(user(role: :user))
    person = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

    huddl =
      generate(
        past_huddl(
          group_id: group.id,
          creator_id: owner.id,
          is_private: false
        )
      )

    HuddlAttendee
    |> Ash.Changeset.for_create(:rsvp, %{huddl_id: huddl.id, user_id: person.id})
    |> Ash.create!(authorize?: false)

    Application.put_env(:huddlz, :notification_queue, FailingQueue)

    assert {:error, _reason} = Communities.suggest_joining(huddl, authorize?: false)
    assert [due] = Communities.huddlz_due_for_join_suggestions!(authorize?: false)
    assert due.id == huddl.id
    assert [] = Notifications.list_for_user!(actor: person)

    Application.put_env(:huddlz, :notification_queue, queue)
    Communities.suggest_joining!(due, authorize?: false)

    assert [suggestion] =
             Enum.filter(
               all_enqueued(worker: DeliverWorker),
               &(&1.args["trigger"] == "group_join_suggestion")
             )

    assert suggestion.args["user_id"] == person.id
    assert [%{trigger: "group_join_suggestion"}] = Notifications.list_for_user!(actor: person)
    assert [] = Communities.huddlz_due_for_join_suggestions!(authorize?: false)
  end

  test "a group closed while the suggestion is being claimed leaves it for a later huddl" do
    owner = generate(user(role: :user))
    person = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
    first = ended_with_rsvp(group, owner, person)

    # The owner closes the group between the check and the claim.
    Huddlz.Repo.query!("""
    CREATE FUNCTION close_group_on_claim() RETURNS trigger AS $$
    BEGIN
      UPDATE groups SET is_public = false WHERE id = NEW.group_id;
      RETURN NEW;
    END
    $$ LANGUAGE plpgsql
    """)

    Huddlz.Repo.query!("""
    CREATE TRIGGER close_group_on_claim BEFORE INSERT ON drop_in_reminders
    FOR EACH ROW EXECUTE FUNCTION close_group_on_claim()
    """)

    Communities.suggest_joining!(first, authorize?: false)
    assert [] = suggestions()
    assert [] = Notifications.list_for_user!(actor: person)

    Huddlz.Repo.query!("DROP TRIGGER close_group_on_claim ON drop_in_reminders")

    Huddlz.Repo.query!("UPDATE groups SET is_public = true WHERE id = $1", [
      Ecto.UUID.dump!(group.id)
    ])

    later = ended_with_rsvp(group, owner, person)
    Communities.suggest_joining!(later, authorize?: false)

    assert [suggestion] = suggestions()
    assert suggestion.args["user_id"] == person.id
    assert suggestion.args["payload"]["huddl_id"] == later.id
  end

  defp ended_with_rsvp(group, owner, person) do
    huddl =
      generate(past_huddl(group_id: group.id, creator_id: owner.id, is_private: false))

    HuddlAttendee
    |> Ash.Changeset.for_create(:rsvp, %{huddl_id: huddl.id, user_id: person.id})
    |> Ash.create!(authorize?: false)

    huddl
  end

  defp suggestions do
    Enum.filter(
      all_enqueued(worker: DeliverWorker),
      &(&1.args["trigger"] == "group_join_suggestion")
    )
  end
end
