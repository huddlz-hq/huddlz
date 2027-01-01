defmodule GroupSettingsSteps do
  use Cucumber.StepDefinition

  import PhoenixTest

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group

  require Ash.Query

  step "I can change the group's details, cover image and visibility", context do
    context.session
    |> assert_has("*", text: "Group settings", exact: true)
    |> assert_has("label", text: "Group name")
    |> assert_has("label", text: "Description")
    |> assert_has("*", text: "Cover image", exact: true)
    |> assert_has("label", text: "Public group")
    |> assert_has("button", text: "Save changes")

    context
  end

  step "I can transfer the group or archive it", context do
    context.session
    |> assert_has("button", text: "Transfer group ownership")
    |> assert_has("button", text: "Archive group")

    context
  end

  step "{string} joins {string}", %{args: [email, name]} = context do
    user = User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
    group = Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
    Communities.join_group!(group.id, %{}, actor: user)
    context
  end

  step "I am no longer asked to transfer ownership to {string}", %{args: [name]} = context do
    refute_has(context.session, "*", text: "Transfer ownership to #{name}?", timeout: 1000)
    context
  end

  step "{string} can be chosen as the new owner", %{args: [name]} = context do
    assert_has(context.session, "option", text: name, timeout: 1000)
    context
  end

  step "{string} still says {string}", %{args: [label, value]} = context do
    context.session
    |> assert_has("label", text: label)
    |> assert_has("textarea", text: value)

    context
  end
end
