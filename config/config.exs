# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# GraphQL documents may contain inline secrets; filtering variables alone cannot
# protect them. Phoenix request logging must also omit the document and inputs.
config :absinthe, log: false

config :phoenix, :filter_parameters, [
  "password",
  "secret",
  "token",
  "webhook",
  "query",
  "variables",
  "code",
  "state",
  "confirm",
  "return_to",
  "url",
  "redirect"
]

config :elixir, :time_zone_database, Tzdata.TimeZoneDatabase

config :ash_graphql, authorize_update_destroy_with_error?: true

config :mime,
  extensions: %{"json" => "application/vnd.api+json"},
  types: %{"application/vnd.api+json" => ["json"]}

config :ash_json_api,
  show_public_calculations_when_loaded?: false,
  authorize_update_destroy_with_error?: true

config :ash_oban, pro?: false

config :huddlz, :notification_queue, Huddlz.Notifications.ObanQueue

# How long a sign-in lasts: both its token and the cookie that carries it.
# Compiled in, so changing it takes a deploy.
config :huddlz, :sign_in_days, 90

config :huddlz, Oban,
  engine: Oban.Engines.Basic,
  lifeline: [rescue_after: {1, :hour}],
  shutdown_grace_period: :timer.seconds(15),
  notifier: Oban.Notifiers.PG,
  queues: [
    default: 10,
    notifications: 10,
    push: 5,
    social: 5,
    profile_picture_cleanup: 5,
    group_image_cleanup: 5,
    huddl_image_cleanup: 5,
    # One map at a time: each is a big download from somebody else's server.
    neighborhoods: 1
  ],
  repo: Huddlz.Repo,
  plugins: [
    # Finished, cancelled and discarded jobs are kept for a week, long enough
    # to see what a failing job said, and then removed.
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Cron,
     crontab: [
       {"@reboot", Huddlz.Sitemaps.Refresh},
       {"*/15 * * * *", Huddlz.Sitemaps.Refresh},
       {"0 3 * * *", Huddlz.Audit.Prune},
       {"15 3 * * *", Huddlz.Accounts.Mailbox.ForgetReleased},
       {"20 3 * * *", Huddlz.Accounts.AccountReport.ForgetHeldWords},
       {"0 15 * * *", Huddlz.Accounts.Stickers.HandOut},
       {"*/5 * * * *", Huddlz.Communities.Workers.ReportDiscardedSeries},
       {"*/5 * * * *", Huddlz.Admin.Impersonation.Expire},
       {"*/10 * * * *", Huddlz.Outside.FindNeighborhoods},
       # Catches slugs written by the previous release during a deploy.
       {"@reboot", Huddlz.Communities.Group.SlugRepair},
       {"30 3 * * *", Huddlz.Communities.Group.SlugRepair}
     ]}
  ]

# Rate limits on the authentication actions, enforced at the Ash action layer (see
# `Huddlz.Accounts.User` and `Huddlz.RateLimit`). They count per email, except
# network_sign_ups. That one leaves room for a table of people signing up on the
# same Wi-Fi.
config :huddlz, :auth_rate_limits,
  sign_in: [limit: 10, per: :timer.minutes(1)],
  register: [limit: 5, per: :timer.minutes(1)],
  network_sign_ups: [limit: 20, per: :timer.hours(24)],
  password_reset: [limit: 3, per: :timer.hours(1)],
  delete_account: [limit: 5, per: :timer.minutes(5)]

config :ash,
  default_string_length_count: :codepoints,
  allow_forbidden_field_for_relationships_by_default?: true,
  include_embedded_source_by_default?: false,
  show_keysets_for_all_actions?: false,
  default_page_type: :keyset,
  policies: [no_filter_static_forbidden_reads?: false],
  keep_read_action_loads_when_loading?: false,
  default_actions_require_atomic?: true,
  read_action_after_action_hooks_in_order?: true,
  bulk_actions_default_to_errors?: true

config :spark,
  formatter: [
    remove_parens?: true,
    "Ash.Resource": [
      section_order: [
        :graphql,
        :json_api,
        :authentication,
        :tokens,
        :postgres,
        :resource,
        :code_interface,
        :actions,
        :policies,
        :pub_sub,
        :preparations,
        :changes,
        :validations,
        :multitenancy,
        :attributes,
        :relationships,
        :calculations,
        :aggregates,
        :identities
      ]
    ],
    "Ash.Domain": [
      section_order: [
        :graphql,
        :json_api,
        :resources,
        :policies,
        :authorization,
        :domain,
        :execution
      ]
    ]
  ]

config :huddlz,
  ecto_repos: [Huddlz.Repo],
  generators: [timestamp_type: :utc_datetime],
  ash_domains: [
    Huddlz.Accounts,
    Huddlz.Admin,
    Huddlz.Communities,
    Huddlz.Notifications,
    Huddlz.Outside,
    Huddlz.Mcp
  ]

# Geocoding adapter (compile-time)
config :huddlz, :geocoding, adapter: Huddlz.Geocoding.Google

# Platforms a group can connect a place on. Client ids and secrets come
# from the environment at runtime; without them the hand-off cannot start.
config :huddlz, :social,
  callback_origin: nil,
  slack: [client_id: nil, client_secret: nil],
  discord: [client_id: nil, client_secret: nil]

# Places autocomplete adapter (compile-time)
config :huddlz, :places, adapter: Huddlz.Places.Google

# Configures the endpoint
config :huddlz, HuddlzWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: HuddlzWeb.ErrorHTML, json: HuddlzWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Huddlz.PubSub,
  live_view: [signing_salt: "f9kQ6lPB"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :huddlz, Huddlz.Mailer, adapter: Swoosh.Adapters.Local

# Configure email settings
config :huddlz, :email,
  from_address: "support@huddlz.com",
  from_name: "huddlz support"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.28.2",
  huddlz: [
    args:
      ~w(js/app.js --bundle --format=esm --splitting --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.5",
  huddlz: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

if config_env() in [:prod, :test] do
  config :logger, :default_handler,
    filters: [
      remote_gl: {&:logger_filters.remote_gl/2, :stop},
      private_crashes: {&Huddlz.CrashLog.filter/2, []}
    ]
end

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
