defmodule Huddlz.Outside.Wave do
  @moduledoc """
  A hello someone left where a public huddl meets, for whoever comes by next.
  Their character keeps standing there, waving.

  A wave is one of a few gestures, never words, and nobody is told whose it
  is: it carries a copy of the character's look and no name. One per person
  per huddl, and they can take it back.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Outside,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Huddlz.Accounts.ConfirmedWrites],
    notifiers: [Ash.Notifier.PubSub]

  alias Huddlz.Outside.Look

  @hellos [hi: "👋", party: "🎉", love: "❤️", laugh: "😄"]

  # More than these and nobody could tell them apart.
  @most 400

  postgres do
    table "outside_waves"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete, index?: true
      reference :huddl, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :leave do
      accept [:hello]
      argument :huddl_id, :uuid, allow_nil?: false

      upsert? true
      upsert_identity :one_per_huddl
      upsert_fields [:hello, :look, :updated_at]

      change manage_relationship(:huddl_id, :huddl, type: :append)
      change relate_actor(:user)

      change fn changeset, %{actor: actor} ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          character = Huddlz.Outside.get_character!(actor.id, actor: actor)
          look = if character, do: character.look, else: %Look{}
          Ash.Changeset.force_change_attribute(changeset, :look, look)
        end)
      end
    end

    destroy :take_back

    read :mine do
      argument :huddl_ids, {:array, :uuid}, allow_nil?: false
      filter expr(huddl_id in ^arg(:huddl_ids) and user_id == ^actor(:id))
    end

    read :at do
      description "The newest waves at some huddlz, without whose they are."
      argument :huddl_ids, {:array, :uuid}, allow_nil?: false
      filter expr(huddl_id in ^arg(:huddl_ids) and huddl.is_publicly_visible)

      prepare build(
                select: [:id, :huddl_id, :hello, :look, :updated_at],
                sort: [updated_at: :desc],
                limit: @most
              )
    end
  end

  policies do
    policy action(:leave) do
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if Huddlz.Outside.Checks.PublicHuddl
    end

    policy action(:at) do
      authorize_if always()
    end

    policy action(:take_back) do
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if relates_to_actor_via(:user)
    end

    policy action([:read, :mine]) do
      authorize_if relates_to_actor_via(:user)
    end

    policy action(:destroy) do
      description "Only with the account it belongs to"
      forbid_if always()
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "outside"
    transform fn notification -> {:waves_changed, notification.data.huddl_id} end
    publish :leave, "waves"
    publish :take_back, "waves"
  end

  attributes do
    uuid_primary_key :id

    attribute :hello, :atom do
      allow_nil? false
      constraints one_of: Keyword.keys(@hellos)
    end

    attribute :look, Look, allow_nil?: false
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User, allow_nil?: false
    belongs_to :huddl, Huddlz.Communities.Huddl, allow_nil?: false
  end

  identities do
    identity :one_per_huddl, [:huddl_id, :user_id]
  end

  @doc "The gestures to pick from, as `{hello, emoji}`."
  def hellos, do: @hellos
end
