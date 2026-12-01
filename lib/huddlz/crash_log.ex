defmodule Huddlz.CrashLog do
  @moduledoc """
  Formats web and job crashes at the log sink. OTP and Bandit may include the
  last message, process state or argument values in their formatted message.
  Keep the exception type and stack locations for diagnosing failures.
  """

  @boundaries [Phoenix.LiveView.Channel, Bandit.Pipeline, Oban.Queues.Executor]

  def filter(%{meta: %{crash_reason: {reason, stack}} = meta} = entry, _) when is_list(stack) do
    if Map.has_key?(meta, :request_id) or Enum.any?(stack, &boundary?/1) do
      type = if is_exception(reason), do: inspect(reason.__struct__), else: "process exit"

      %{
        entry
        | msg: {:string, [type, frames(stack)]},
          meta: Map.take(meta, [:time, :pid, :gl, :request_id])
      }
    else
      :ignore
    end
  end

  def filter(_entry, _opts), do: :ignore

  defp frames(stack) do
    for {module, function, args, location} <- stack do
      arity = if is_list(args), do: length(args), else: args
      ["\n    ", Exception.format_stacktrace_entry({module, function, arity, location})]
    end
  end

  defp boundary?({module, _, _, _}), do: module in @boundaries
  defp boundary?(_), do: false
end
