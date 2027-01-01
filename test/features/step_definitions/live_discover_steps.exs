defmodule LiveDiscoverSteps do
  @moduledoc "What someone with Discover open does about huddlz published since."
  use Cucumber.StepDefinition

  import PhoenixTest

  step "I ask for the new huddlz", context do
    session = click_button(context.session, "new huddl")
    Map.merge(context, %{session: session, conn: session})
  end
end
