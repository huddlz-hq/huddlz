defmodule Huddlz.Notifications.PushSettings do
  @moduledoc """
  What the app's notification settings show: which kinds of notification the
  person can switch, where each switch stands, and which are always sent.

  The server names every kind, so a new trigger appears in the app without an
  app release. The choices follow the person to every phone they sign in on.
  Whether a phone gets pushes at all is `Huddlz.Notifications.PushDevice`.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Notifications,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshJsonApi.Resource]

  alias Huddlz.Notifications.PushSettings.Actions

  json_api do
    type "push_settings"

    routes do
      route :get, "/push_settings", :get
      route :patch, "/push_settings", :update
    end
  end

  @key [type: :string, allow_nil?: false, description: "Names the kind of notification"]
  @label [type: :string, allow_nil?: false, description: "What to call it in the app"]

  @fields [
    switches: [
      type: {:array, :map},
      allow_nil?: false,
      description: "Kinds the person can turn on and off",
      constraints: [
        items: [
          fields: [key: @key, label: @label, enabled: [type: :boolean, allow_nil?: false]]
        ]
      ]
    ],
    always_sent: [
      type: {:array, :map},
      allow_nil?: false,
      description: "Kinds sent whenever notifications are on",
      constraints: [items: [fields: [key: @key, label: @label]]]
    ]
  ]

  actions do
    action :get, :map do
      description "Read which push notifications you get in the app."
      constraints fields: @fields
      run Actions.Get
    end

    action :update, :map do
      description "Turn kinds of push notification on or off. Kinds you leave out stay as they are."
      constraints fields: @fields

      argument :preferences, :map do
        description "Switch keys, each with true or false"
        allow_nil? false
      end

      run Actions.Update
    end
  end

  policies do
    policy action([:get, :update]) do
      authorize_if actor_present()
    end
  end
end
