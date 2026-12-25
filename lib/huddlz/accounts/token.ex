defmodule Huddlz.Accounts.Token do
  @moduledoc """
  Token resource for managing authentication tokens and revocations. The
  token extension adds the attributes and the actions it needs; the ones
  written here differ from its own or belong to huddlz.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Accounts,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication.TokenResource],
    data_layer: AshPostgres.DataLayer

  postgres do
    table "tokens"
    repo Huddlz.Repo
  end

  actions do
    defaults [:read]

    # Answers with an error for a token it cannot read, so the caller treats
    # that token as revoked. The extension's own version finds nothing instead.
    action :revoked?, :boolean do
      description "Returns true if a revocation token is found for the provided token"
      argument :token, :string, sensitive?: true
      argument :jti, :string, sensitive?: true

      run AshAuthentication.TokenResource.IsRevoked
    end

    create :store_token do
      description "Stores a token used for the provided purpose."
      accept [:extra_data, :purpose]
      argument :token, :string, allow_nil?: false, sensitive?: true
      change set_attribute(:extra_data, context(:password_reset_binding), set_when_nil?: false)
      change AshAuthentication.TokenResource.StoreTokenChange
    end

    create :store_reset_request do
      description """
      Records that a password reset link was asked for; see
      `Huddlz.Accounts.PasswordReset`. No token is signed for it, so there is
      nothing to present anywhere: it is a row that is revoked along with the
      account's tokens.
      """

      accept [:jti, :subject, :expires_at, :extra_data]
      change set_attribute(:purpose, "password_reset_request")
    end

    destroy :discard_confirmation_links do
      description "Removes a subject's stored confirmation links once its address is confirmed."
      argument :subject, :string, allow_nil?: false, sensitive?: true

      change filter(expr(subject == ^arg(:subject) and purpose == "confirm_new_user"))
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      description "AshAuthentication can interact with the token resource"
      authorize_if always()
    end

    policy always() do
      description "No one aside from AshAuthentication can interact with the tokens resource."
      forbid_if always()
    end
  end

  attributes do
    create_timestamp :created_at
    update_timestamp :updated_at
  end
end
