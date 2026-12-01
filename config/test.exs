import Config

config :huddlz, Oban, testing: :manual
config :bcrypt_elixir, log_rounds: 1

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

config :ash, :disable_async?, true
config :ash, :missed_notifications, :ignore

# Set environment to test for test-specific behavior
config :huddlz, env: :test

# Rate limiting is off by default in test so the suite isn't throttled; the
# rate-limit test files enable it for their own scope. Limits are small so those
# tests trip the limit in a few calls.
config :huddlz, :rate_limit_enabled, false

config :huddlz, :auth_rate_limits,
  sign_in: [limit: 5, per: :timer.minutes(1)],
  register: [limit: 5, per: :timer.minutes(1)],
  password_reset: [limit: 5, per: :timer.hours(1)],
  delete_account: [limit: 5, per: :timer.minutes(5)]

# Configure PhoenixTest
config :phoenix_test, :endpoint, HuddlzWeb.Endpoint

# Disable swoosh api client in test
config :swoosh, :api_client, false

# Adapters (compile-time)
# Chromium reads the uploaded files through the running endpoint. LiveViews
# may serve a final update while the scenario process is shutting down.
storage =
  if System.get_env("HUDDLZ_BROWSER_TEST") == "1",
    do: Huddlz.Storage.Local,
    else: Huddlz.MockStorage

config :huddlz, :storage, adapter: storage
config :huddlz, :geocoding, adapter: Huddlz.MockGeocoding
config :huddlz, :places, adapter: Huddlz.MockPlaces
config :huddlz, geocoding_req_plug: {Req.Test, Huddlz.Geocoding.Google}
config :huddlz, places_req_plug: {Req.Test, Huddlz.Places.Google}
config :huddlz, social_req_plug: {Req.Test, Huddlz.Social}

config :huddlz, :social,
  slack: [client_id: "slack-client", client_secret: "slack-secret"],
  discord: [client_id: "discord-client", client_secret: "discord-secret"]

# Real Google adapters read this key for request headers; the configured
# MockGeocoding/MockPlaces adapters mean live code never sends it, but the
# *_req_plug-backed adapter tests need a non-nil value.
config :huddlz, :google_maps, api_key: "test-google-maps-key", embed_key: "test-embed-key"
config :huddlz, Huddlz.Repo, pool: Ecto.Adapters.SQL.Sandbox
config :huddlz, :sql_sandbox?, true

# CORS — allow all origins so tests don't have to configure them
config :huddlz, :cors_origins, :all
