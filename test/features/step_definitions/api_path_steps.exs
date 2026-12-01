defmodule ApiPathSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Phoenix.ConnTest

  @endpoint HuddlzWeb.Endpoint

  step "I request a group with an encoded identifier through JSON:API", context do
    Map.put(context, :response, get(context.conn, "/api/json/groups/%30"))
  end

  step "JSON:API tells me the address was not found", %{response: response} = context do
    assert %{"errors" => [%{"status" => "404", "code" => "no_route_found"}]} =
             json_response(response, 404)

    context
  end
end
