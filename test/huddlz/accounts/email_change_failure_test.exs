defmodule Huddlz.Accounts.EmailChangeFailureTest do
  use Huddlz.DataCase, async: false

  alias Huddlz.Accounts.EmailChangeDelivery
  alias Huddlz.Mailer
  alias Huddlz.Repo

  defmodule RejectMail do
    use Swoosh.Adapter

    @impl true
    def deliver(email, _opts), do: {:error, {422, email.text_body}}
  end

  test "a delivery failure records the provider status without the approval link" do
    original = Application.fetch_env!(:huddlz, Mailer)
    on_exit(fn -> Application.put_env(:huddlz, Mailer, original) end)
    Application.put_env(:huddlz, Mailer, adapter: RejectMail)

    job =
      EmailChangeDelivery.new(%{
        to: "old@example.com",
        old_email: "old@example.com",
        new_email: "new@example.com",
        token: "private-approval-marker"
      })
      |> Oban.insert!()

    assert %{failure: 1} = Oban.drain_queue(queue: :notifications, with_safety: true)
    [failure] = Repo.reload!(job).errors
    assert failure["error"] =~ "422"
    refute failure["error"] =~ "private-approval-marker"
  end
end
