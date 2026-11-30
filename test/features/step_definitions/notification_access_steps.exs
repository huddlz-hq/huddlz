defmodule NotificationAccessSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl

  # ===== Arranging and acting =====

  step "the owner makes {string} members-only", %{args: [title]} = context do
    huddl = find_huddl(title)
    Communities.update_huddl!(huddl, %{is_private: true}, actor: owner_of(huddl))
    context
  end

  step "{string} RSVPs to {string}", %{args: [email, title]} = context do
    Communities.rsvp_huddl!(find_huddl(title), actor: find_user(email))
    context
  end

  step "{string} is a day away and reminders go out", %{args: [title]} = context do
    starts_in(title, 20 * 60)
    Huddlz.ObanTriggers.run!(Huddl, :send_24h_reminder)
    context
  end

  step "{string} is an hour away and reminders go out", %{args: [title]} = context do
    starts_in(title, 30)
    Huddlz.ObanTriggers.run!(Huddl, :send_1h_reminder)
    context
  end

  step "{string} gives up their spot on {string}", %{args: [email, title]} = context do
    Communities.cancel_rsvp_huddl!(find_huddl(title), actor: find_user(email))
    context
  end

  # ===== Outcomes =====

  step "{string} is emailed a confirmation of their RSVP to {string}",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "You're going to #{title}" in subjects(context, email)
    context
  end

  step "{string} is emailed a reminder that {string} is tomorrow",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Tomorrow: #{title}" in subjects(context, email)
    context
  end

  step "{string} is emailed a reminder that {string} is starting soon",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Starting soon: #{title}" in subjects(context, email)
    context
  end

  step "{string} is emailed that they got a spot at {string}",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "You're in: #{title}" in subjects(context, email)
    context
  end

  # ===== Helpers =====

  defp starts_in(title, minutes) do
    starts_at = DateTime.add(DateTime.utc_now(), minutes, :minute)

    title
    |> find_huddl()
    |> Ash.Seed.update!(%{starts_at: starts_at, ends_at: DateTime.add(starts_at, 1, :hour)})
  end

  # Delivers everything queued and keeps every email sent so far in the scenario.
  defp deliver_queued(context) do
    Oban.drain_queue(queue: :notifications)

    sent =
      Stream.repeatedly(fn ->
        receive do
          {:email, sent} -> sent
        after
          0 -> nil
        end
      end)
      |> Enum.take_while(& &1)

    Map.update(context, :delivered_emails, sent, &(&1 ++ sent))
  end

  defp emails(context, email, subject_prefixes) do
    Enum.filter(context.delivered_emails, fn sent ->
      Enum.any?(sent.to, fn {_name, to} -> to == email end) and
        String.starts_with?(sent.subject, subject_prefixes)
    end)
  end

  defp subjects(context, email), do: context |> emails(email, [""]) |> Enum.map(& &1.subject)

  defp owner_of(huddl) do
    Ash.load!(huddl, [group: :owner], authorize?: false).group.owner
  end

  defp find_user(email) do
    User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
  end

  # The next date when the title names a series. Members-only huddlz and
  # drafts are found too, which the public read would leave out.
  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.Query.sort(starts_at: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end
end
