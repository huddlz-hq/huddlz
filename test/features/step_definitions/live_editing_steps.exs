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

  step "I edit the draft {string}", %{args: [title]} = context do
    %{id: id, group: group} = draft(context, title)
    session = visit(context.session, "/groups/#{group.slug}/huddlz/#{id}/edit")
    Map.merge(context, %{session: session, conn: session})
  end

  step "the owner publishes the draft {string}", %{args: [title]} = context do
    draft = draft(context, title)
    Communities.publish_huddl!(draft, actor: draft.group.owner)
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

  defp draft(context, title) do
    context.huddls
    |> Enum.find(&(&1.title == title))
    |> Ash.load!([group: :owner], authorize?: false)
  end
end
