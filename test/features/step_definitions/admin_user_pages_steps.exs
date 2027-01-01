defmodule AdminUserPagesSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator

  step "{int} people named {string} have accounts", %{args: [count, name]} = context do
    for n <- 1..count, do: person(name, n, [])
    context
  end

  step "{int} people named {string} were suspended one after another",
       %{args: [count, name]} = context do
    for n <- 1..count do
      suspended_at = DateTime.add(DateTime.utc_now(), n - count, :hour)
      person(name, n, suspended_at: suspended_at, suspension_reason: "Spam")
    end

    context
  end

  defp person(name, n, attrs) do
    number = String.pad_leading("#{n}", 2, "0")

    [email: "#{String.downcase(name)}#{number}@example.com", display_name: "#{name} #{number}"]
    |> Keyword.merge(attrs)
    |> user()
    |> generate()
  end
end
