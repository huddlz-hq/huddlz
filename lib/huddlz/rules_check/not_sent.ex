defmodule Huddlz.RulesCheck.NotSent do
  @moduledoc """
  Why someone's words didn't go out, for them alone to read.

  Reasons:

    * `:not_agreed` - they haven't agreed to have their words read
    * `:ask` - the words could be read badly; the writer can send them as they are
    * `:blocked` - the words break a rule, or Claude won't read them; the writer can
      change them
    * `:held` - a threat or a risk to a child; huddlz staff will look at them
    * `:unavailable` - the words couldn't be read just now

  `:field` is where the words were written. `:rule` and `:quote` say what was found,
  as in `Huddlz.RulesCheck.check/2`, and either can be `nil`.
  """
  use Splode.Error, fields: [:field, :reason, :rule, :quote], class: :invalid

  def message(error), do: explain(error)

  @doc "What to tell the writer. An error's message also says where in the code it came from."
  def explain(%{reason: :not_agreed}),
    do: "Agree to have your words checked before you send them."

  def explain(%{reason: :ask} = error),
    do: "#{found(error, "could read as")} Send it as it is, or change the words."

  def explain(%{reason: :blocked, rule: nil}),
    do: "This may go against the Code of Conduct. Change the words."

  def explain(%{reason: :blocked} = error),
    do: "#{found(error, "looks like")} The Code of Conduct doesn't allow that. Change the words."

  def explain(%{reason: :held} = error),
    do: "#{found(error, "reads as")} It wasn't sent, and huddlz staff will look at it."

  def explain(%{reason: :unavailable}),
    do: "We can't check messages right now. Try again in a few minutes."

  defp found(%{rule: nil}, _verb), do: "This might break the rules."
  defp found(%{rule: rule, quote: nil}, verb), do: "This #{verb} #{rule}."
  defp found(%{rule: rule, quote: quote}, verb), do: "“#{quote}” #{verb} #{rule}."

  @doc "The name API clients tell the reasons apart by."
  def code(%{reason: :not_agreed}), do: "agreement_required"
  def code(%{reason: :ask}), do: "confirmation_required"
  def code(%{reason: :blocked}), do: "breaks_rules"
  def code(%{reason: :held}), do: "held_for_staff"
  def code(%{reason: :unavailable}), do: "check_unavailable"

  defimpl AshPhoenix.FormData.Error do
    alias Huddlz.RulesCheck.NotSent

    def to_form_error(error), do: {error.field, NotSent.explain(error), []}
  end

  defimpl AshGraphql.Error do
    alias Huddlz.RulesCheck.NotSent

    def to_error(error) do
      message = NotSent.explain(error)

      %{
        message: message,
        short_message: message,
        vars: Map.take(error, [:rule, :quote]),
        code: NotSent.code(error),
        fields: [error.field]
      }
    end
  end

  defimpl AshJsonApi.ToJsonApiError do
    alias Huddlz.RulesCheck.NotSent

    def to_json_api_error(error) do
      %AshJsonApi.Error{
        id: Ash.UUID.generate(),
        status_code: 422,
        code: NotSent.code(error),
        title: "NotSent",
        detail: NotSent.explain(error),
        meta: %{rule: error.rule, quote: error.quote}
      }
    end
  end
end
