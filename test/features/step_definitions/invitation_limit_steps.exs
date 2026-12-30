defmodule InvitationLimitSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Swoosh.TestAssertions, only: [refute_email_sent: 1]

  alias Huddlz.Communities

  step "invitations are limited per day", _context do
    Huddlz.RateLimitTestHelper.enable_rate_limiting()
  end

  step "{string} has one invitation left today for {string}",
       %{args: [email, group_name]} = context do
    owner = find_user(context, email)
    group = find_group(context, group_name)

    for number <- 1..29 do
      Communities.invite_to_group_by_email!(
        group.id,
        "guest-#{number}+inv-limit@example.com",
        :member,
        actor: owner
      )
    end

    :ok
  end

  step "no invitation should reach {string}", %{args: [email]} do
    Oban.drain_queue(queue: :notifications)
    refute_email_sent(to: email)
    :ok
  end

  step "I add {string} to {string}", %{args: [email, group_name]} = context do
    assert {:ok, _member} = add(context, email, group_name)
    :ok
  end

  step "I can't add {string} to {string} today", %{args: [email, group_name]} = context do
    assert {:error, error} = add(context, email, group_name)

    assert Exception.message(error) =~
             "You can invite or add 30 people a day. Try again tomorrow."

    :ok
  end

  # Who adds them is said only as it runs, which an action allows.
  defp add(context, email, group_name) do
    Huddlz.Communities.GroupMember
    |> Ash.Changeset.for_create(:add_member, %{
      group_id: find_group(context, group_name).id,
      user_id: find_user(context, email).id
    })
    |> Ash.create(actor: context.current_user)
  end

  defp find_user(context, email),
    do: Enum.find(context.users, &(to_string(&1.email) == email))

  defp find_group(context, name),
    do: Enum.find(context.groups, &(to_string(&1.name) == name))
end
