defmodule Huddlz.Notifications.JobMail do
  @moduledoc """
  Records acknowledged mail on its Oban job. If the provider accepts a message
  and the node stops before recording it, the next attempt sends it again.
  """
  import Ecto.Query

  alias Huddlz.Mailer
  alias Huddlz.Repo
  alias Oban.Job

  def deliver(_email, %Job{meta: %{"mail_handoff" => "sent"}}), do: {:ok, :already_sent}

  def deliver(email, job) do
    with {:ok, _} = sent <- Mailer.deliver(email) do
      :ok = mark_sent(job)
      sent
    end
  end

  def mark_sent(%Job{__meta__: %{state: :loaded}, id: id}) do
    query =
      from j in Job,
        where: j.id == ^id,
        update: [
          set: [meta: fragment("jsonb_set(?, '{mail_handoff}', to_jsonb('sent'::text))", j.meta)]
        ]

    {1, _} = Repo.update_all(query, [])
    :ok
  end

  # Synchronous callers and inline jobs have no durable job to acknowledge.
  def mark_sent(nil), do: :ok
  def mark_sent(%Job{__meta__: %{state: :built}}), do: :ok
end
