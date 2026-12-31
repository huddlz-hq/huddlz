defmodule LiveMomentsSteps do
  @moduledoc "Moments that pass while someone has a page open. Nothing is written when they do."
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import PhoenixTest

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.Group

  require Ash.Query

  # Long enough to open the page and look at it first, on a slow machine too.
  @soon 4
  @wait 15_000

  step "{string} in {string} is about to start", %{args: [title, group_name]} = context do
    starts_at = DateTime.add(DateTime.utc_now(), @soon, :second)
    add_huddl(context, title, group_name, starts_at, DateTime.add(starts_at, 1, :hour))
  end

  step "{string} in {string} is just over {int} hours away",
       %{args: [title, group_name, hours]} = context do
    starts_at = DateTime.utc_now() |> DateTime.add(hours, :hour) |> DateTime.add(@soon, :second)
    add_huddl(context, title, group_name, starts_at, DateTime.add(starts_at, 1, :hour))
  end

  step "{string} in {string} is about to end", %{args: [title, group_name]} = context do
    ends_at = DateTime.add(DateTime.utc_now(), @soon, :second)
    add_huddl(context, title, group_name, DateTime.add(ends_at, -1, :hour), ends_at)
  end

  step "the invitation of {string} to {string} is about to expire",
       %{args: [email, group_name]} = context do
    group = find_group(group_name)
    invitee = Accounts.get_by_email!(email, authorize?: false)

    [actor: invitee]
    |> Communities.group_invitations_for_actor!()
    |> Enum.find(&(&1.group_id == group.id))
    |> Ash.Seed.update!(%{expires_at: DateTime.add(DateTime.utc_now(), @soon, :second)})

    context
  end

  step "soon the page I have open says {string}", %{args: [text]} = context do
    session = assert_has(context.session, "*", text: text, timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  step "soon the page I have open no longer lists {string}", %{args: [text]} = context do
    session = refute_has(context.session, "*", text: text, timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  defp add_huddl(context, title, group_name, starts_at, ends_at) do
    group = find_group(group_name)

    huddl =
      generate(
        past_huddl(
          title: title,
          group_id: group.id,
          creator_id: group.owner_id,
          starts_at: starts_at,
          ends_at: ends_at
        )
      )

    Map.update(context, :huddls, [huddl], &[huddl | &1])
  end

  defp find_group(name),
    do: Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
end
