defmodule Huddlz.Accounts.WordsBeingRead do
  @moduledoc """
  Marks that someone's words are being read at this moment, so that the same words
  aren't read twice side by side: one reading could let through what the other is about
  to hold. `Huddlz.RulesCheck.CheckWords` makes a mark first and takes it away last.

  The words themselves aren't here, only a fingerprint of them. The database keeps it
  because that's what every server shares. When a server is cut off before it could take
  its mark away, the mark stops counting by itself.
  """
  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Huddlz.RulesCheck

  require Ash.Query

  # Reading takes `RulesCheck.longest/0` at most, and what follows it far less than this.
  @to_spare :timer.seconds(30)

  postgres do
    table "words_being_read"
    repo Huddlz.Repo

    references do
      reference :writer, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :start do
      description "System-only: fails while the same words by the same person are being read"
      accept [:writer_id, :fingerprint]

      change set_attribute(:until, &__MODULE__.until/0)

      # Deleting an account looks at what's being read; see `Huddlz.Accounts.Mailbox`.
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:writer_id]}

      change before_action(fn changeset, _context ->
               __MODULE__
               |> Ash.Query.filter(until < now())
               |> Ash.bulk_destroy!(:destroy, %{}, authorize?: false)

               changeset
             end)
    end
  end

  policies do
    policy always() do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :fingerprint, :string do
      allow_nil? false
      sensitive? true
    end

    attribute :until, :utc_datetime_usec do
      description "When the mark stops counting, if nobody has taken it away"
      allow_nil? false
    end
  end

  relationships do
    belongs_to :writer, Huddlz.Accounts.User do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :one_at_a_time, [:writer_id, :fingerprint]
  end

  @doc false
  def until,
    do: DateTime.add(DateTime.utc_now(), RulesCheck.longest() + @to_spare, :millisecond)
end
