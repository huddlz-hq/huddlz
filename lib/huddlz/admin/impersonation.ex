defmodule Huddlz.Admin.Impersonation do
  @moduledoc """
  One browser impersonation: its initiating administrator, target person,
  start and stop. Shared audit versions and group activity reference this
  record directly.

  Only administrators start impersonation. Self-targeting and administrator
  targets are unsupported in this release; the initiator may stop it.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Admin,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query

  alias Huddlz.Accounts.{Token, User}

  @doc false
  def close_if_open!(id) do
    __MODULE__
    |> Ash.Query.filter(id == ^id and is_nil(ended_at))
    |> Ash.bulk_update!(:stop, %{}, authorize?: false, strategy: [:atomic], return_errors?: true)

    :ok
  end

  @doc false
  def close_expired! do
    # Older records have no token identifiers. After a full token lifetime
    # neither the original viewing nor its saved sign-in can still be active.
    lifetime =
      User
      |> AshAuthentication.Info.authentication_tokens_token_lifetime!()
      |> AshAuthentication.Utils.lifetime_to_seconds()

    cutoff = DateTime.add(DateTime.utc_now(), -lifetime, :second)

    __MODULE__
    |> Ash.Query.filter(
      is_nil(ended_at) and
        ((is_nil(viewing_jti) and started_at < ^cutoff) or
           (not is_nil(viewing_jti) and not credentials_active))
    )
    |> Ash.bulk_update!(:stop, %{}, authorize?: false, strategy: [:atomic], return_errors?: true)

    :ok
  end

  postgres do
    table "impersonations"
    repo Huddlz.Repo

    references do
      reference :admin, on_delete: :delete
      reference :user, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    action :resolve_session, :struct do
      description "Resolve an active browser impersonation belonging to the current actor"
      constraints instance_of: __MODULE__
      allow_nil? true
      argument :id, :uuid, allow_nil?: false
      run Huddlz.Admin.Impersonation.ResolveSession
    end

    create :start do
      description "Begin viewing huddlz as the given person"
      accept [:user_id, :viewing_jti, :admin_jti]

      change relate_actor(:admin)

      validate fn changeset, %{actor: actor} ->
        user_id = Ash.Changeset.get_attribute(changeset, :user_id)

        cond do
          is_nil(user_id) ->
            :ok

          actor && user_id == actor.id ->
            {:error, field: :user_id, message: "You are already yourself."}

          true ->
            case Ash.get(User, user_id, authorize?: false) do
              {:ok, %User{role: :admin}} ->
                {:error, field: :user_id, message: "Administrators cannot be viewed as."}

              {:ok, _user} ->
                :ok

              {:error, _} ->
                {:error, field: :user_id, message: "That person no longer exists."}
            end
        end
      end
    end

    update :stop do
      description "Stop viewing as the person and stamp when"
      accept []
      change filter(expr(is_nil(ended_at)))
      change set_attribute(:ended_at, &DateTime.utc_now/0)
    end
  end

  policies do
    policy action(:resolve_session) do
      authorize_if actor_present()
    end

    policy action(:start) do
      authorize_if actor_attribute_equals(:role, :admin)
    end

    policy action(:stop) do
      authorize_if expr(admin_id == ^actor(:id))
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:role, :admin)
    end
  end

  attributes do
    uuid_primary_key :id
    create_timestamp :started_at
    attribute :viewing_jti, :string, sensitive?: true
    attribute :admin_jti, :string, sensitive?: true
    attribute :ended_at, :utc_datetime_usec
  end

  relationships do
    has_one :viewing_token, Token do
      source_attribute :viewing_jti
      destination_attribute :jti
    end

    has_one :admin_token, Token do
      source_attribute :admin_jti
      destination_attribute :jti
    end

    belongs_to :admin, User do
      allow_nil? false
    end

    belongs_to :user, User do
      allow_nil? false
    end
  end

  calculations do
    # A viewing lasts at most a day, however long the sign-ins behind it do.
    calculate :credentials_active,
              :boolean,
              expr(
                started_at > ago(1, :day) and
                  exists(viewing_token, purpose == "user" and expires_at > now()) and
                  exists(admin_token, purpose == "user" and expires_at > now())
              )
  end
end
