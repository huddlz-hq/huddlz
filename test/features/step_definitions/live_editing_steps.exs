defmodule LiveEditingSteps do
  @moduledoc "What someone else does to a huddl while its edit form is open."
  use Cucumber.StepDefinition

  import PhoenixTest

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl

  require Ash.Query

  step "the owner changes the description of {string} to {string}",
       %{args: [title, description]} = context do
    huddl =
      Huddl
      |> Ash.Query.filter(title == ^title)
      |> Ash.Query.load(group: :owner)
      |> Ash.read_one!(authorize?: false)

    Communities.update_huddl!(huddl, %{description: description}, actor: huddl.group.owner)
    context
  end

  step "the description I am editing is {string}", %{args: [description]} = context do
    session =
      assert_has(context.session, "textarea[name='form[description]']",
        text: description,
        timeout: 1_000
      )

    Map.merge(context, %{session: session, conn: session})
  end
end
