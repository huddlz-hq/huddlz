defmodule Huddlz.Notifications.JobMail do
  @moduledoc """
  Reserves the provider handoff on the durable job before sending. When a node
  disappears during handoff, the next attempt cannot establish whether mail
  was accepted and leaves the job cancelled for inspection.
  """
  import Ecto.Query

  alias Huddlz.JobRecovery
  alias Huddlz.Mailer
  alias Huddlz.Repo
  alias Oban.Job

  # Inline Oban jobs and synchronous callers have no persisted execution.
  def prepare(%Job{__meta__: %{state: :built}}), do: :ok

  def prepare(%Job{meta: %{"mail_handoff" => _state}}), do: :ok

  def prepare(%Job{id: id} = job) do
    if JobRecovery.interrupted?(job) do
      {:cancel, :mail_delivery_unconfirmed}
    else
      unmarked = from(j in Job, where: j.id == ^id and is_nil(j.meta["mail_handoff"]))
      mark(unmarked, "ready")
      :ok
    end
  end

  def deliver(email, nil), do: Mailer.deliver(email)
  def deliver(email, %Job{__meta__: %{state: :built}}), do: Mailer.deliver(email)

  def deliver(email, %Job{id: id}) do
    job = from(j in Job, where: j.id == ^id)
    unclaimed = from(j in job, where: j.meta["mail_handoff"] == "ready")

    case mark(unclaimed, "started") do
      {1, _} -> send_reserved(email, job)
      {0, _} -> previous_delivery(Repo.one(from(j in job, select: j.meta["mail_handoff"])))
    end
  end

  defp previous_delivery("sent"), do: {:ok, :already_sent}
  defp previous_delivery(_), do: {:cancel, :mail_delivery_unconfirmed}

  defp send_reserved(email, job) do
    case Mailer.deliver(email) do
      {:ok, _} = result ->
        {1, _} = mark(job, "sent")
        result

      {:error, _} = error ->
        if rejected?(error) do
          {1, _} = mark(job, "ready")
          error
        else
          {:cancel, :mail_delivery_unconfirmed}
        end
    end
  end

  defp rejected?({:error, {status, _}}) when status in 400..599, do: true
  defp rejected?({:error, {:mail_provider, status}}) when status in 400..599, do: true

  defp rejected?({:error, reason})
       when reason in [:econnrefused, :smtp_unavailable, :mailer_down], do: true

  defp rejected?({:error, %Req.TransportError{reason: reason}})
       when reason in [:econnrefused, :nxdomain], do: true

  defp rejected?(_), do: false

  defp mark(job, state) do
    job
    |> update([j],
      set: [meta: fragment("jsonb_set(?, '{mail_handoff}', to_jsonb(?::text))", j.meta, ^state)]
    )
    |> Repo.update_all([])
  end
end
