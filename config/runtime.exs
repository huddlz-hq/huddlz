import Config
use Envious

# Load environment-specific .env file if it exists
# Production won't have .prod.env - uses system environment variables only
env_file = ".#{config_env()}.env"

if File.exists?(env_file) do
  env_file |> File.read!() |> parse!() |> System.put_env()
end

# Server mode: rel/overlays/bin/server sets PHX_SERVER=true in production
if optional("PHX_SERVER", "false") |> boolean!() do
  config :huddlz, HuddlzWeb.Endpoint, server: true
end

if config_env() == :test and System.get_env("HUDDLZ_BROWSER_TEST") == "1" do
  config :huddlz, HuddlzWeb.Endpoint, server: true
end

# =============================================================================
# Database Configuration (all environments)
# =============================================================================

database_url = required!("DATABASE_URL")
pool_size = optional("POOL_SIZE", "8") |> integer!()
ecto_ipv6 = optional("ECTO_IPV6", "false") |> boolean!()

config :huddlz, Huddlz.Repo,
  url: database_url,
  pool_size: pool_size,
  prepare: :unnamed,
  socket_options: if(ecto_ipv6, do: [:inet6], else: [])

# =============================================================================
# Endpoint Configuration (all environments)
# =============================================================================

secret_key_base = required!("SECRET_KEY_BASE")
host = optional("PHX_HOST", "huddlz.com")
port = optional("PORT", "4000") |> integer!()
http_ip = optional("PHX_IP", "::") |> ip!()
scheme = optional("PHX_SCHEME", "https")
check_origin = optional("PHX_CHECK_ORIGIN", "true") |> boolean!()

# In production (https), use standard port 443 (behind reverse proxy).
# In development (http), use the actual server port (e.g., 4000).
# PHX_URL_PORT overrides both, for a proxy that serves https on another port.
default_url_port = if scheme == "https", do: 443, else: port
url_port = optional("PHX_URL_PORT", to_string(default_url_port)) |> integer!()

config :huddlz, HuddlzWeb.Endpoint,
  url: [host: host, port: url_port, scheme: scheme],
  http: [ip: http_ip, port: port],
  secret_key_base: secret_key_base,
  check_origin: if(check_origin, do: [scheme <> "://" <> host], else: false)

# =============================================================================
# Application Configuration (all environments)
# =============================================================================

config :huddlz,
  token_signing_secret: required!("TOKEN_SIGNING_SECRET")

# See HuddlzWeb.Plugs.Maintenance.
config :huddlz, :maintenance_mode, optional("MAINTENANCE_MODE", "false") |> boolean!()

config :huddlz, :dns_cluster_query, optional("DNS_CLUSTER_QUERY")

# Platforms a group can connect a place on. Leave unset and the Social tab
# says the platform isn't set up on this server. Tests stub the ids in
# config/test.exs, which this would otherwise overwrite. The callback origin
# is for development behind an https tunnel, where the platform must send
# people back to the tunnel rather than to localhost.
if config_env() != :test do
  config :huddlz, :social,
    callback_origin: optional("SOCIAL_CALLBACK_ORIGIN"),
    slack: [
      client_id: optional("SLACK_CLIENT_ID"),
      client_secret: optional("SLACK_CLIENT_SECRET")
    ],
    discord: [
      client_id: optional("DISCORD_CLIENT_ID"),
      client_secret: optional("DISCORD_CLIENT_SECRET")
    ]
end

# Push notifications to the iOS app, through a signing key from the Apple
# Developer account. Until all three are set the server sends no pushes, and
# everything else carries on. Tests set their own in config/test.exs.
if config_env() != :test do
  config :huddlz, :apns,
    key_id: optional("APNS_KEY_ID"),
    team_id: optional("APNS_TEAM_ID"),
    private_key: optional("APNS_PRIVATE_KEY"),
    topic: optional("APNS_TOPIC", "com.huddlz.Huddlz")
end

# The Cloudflare Turnstile keys for the bot check at sign-up (`Huddlz.BotCheck`).
# Until both are set, sign-ups go unchecked.
if config_env() != :test do
  config :huddlz, :turnstile,
    site_key: optional("TURNSTILE_SITE_KEY"),
    secret_key: optional("TURNSTILE_SECRET_KEY")
end

# The Claude API key for the rules check (`Huddlz.RulesCheck`).
if config_env() != :test do
  config :huddlz, :anthropic, api_key: optional("ANTHROPIC_API_KEY")
end

# =============================================================================
# Mailer Configuration
# =============================================================================

# Convert module name string to actual module atom
# E.g., "Swoosh.Adapters.Test" -> Swoosh.Adapters.Test
mailer_adapter =
  optional("MAILER_ADAPTER", "Swoosh.Adapters.Mailgun")
  |> String.split(".")
  |> Enum.map(&String.to_atom/1)
  |> Module.concat()

mailer_opts =
  case mailer_adapter do
    Swoosh.Adapters.Mailgun ->
      [
        adapter: mailer_adapter,
        api_key: required!("MAILGUN_API_KEY"),
        domain: required!("MAILGUN_DOMAIN")
      ]

    _ ->
      [adapter: mailer_adapter]
  end

config :huddlz, Huddlz.Mailer, mailer_opts

# =============================================================================
# Storage Configuration (adapter set in compile-time configs)
# =============================================================================

# =============================================================================
# Google Maps Configuration (geocoding + places)
# =============================================================================

google_maps_api_key =
  if config_env() == :prod,
    do: required!("GOOGLE_MAPS_API_KEY"),
    else: optional("GOOGLE_MAPS_API_KEY")

config :huddlz, :google_maps, api_key: google_maps_api_key

# Browser key for the map on the huddl page. Restrict it to the site's domains
# and the Maps Embed API; without it the huddl page shows no map. Tests keep the
# fixed key from config/test.exs, so a value in .test.env can't change them.
google_maps_embed_key = optional("GOOGLE_MAPS_EMBED_KEY")

if config_env() != :test and google_maps_embed_key not in [nil, ""] do
  config :huddlz, :google_maps, embed_key: google_maps_embed_key
end

if config_env() == :prod do
  # ReqS3 reads the endpoint and credentials from the environment. The uploads
  # bucket must be private with public object ACLs and anonymous listing disabled.
  required!("AWS_ENDPOINT_URL_S3")
  required!("AWS_ACCESS_KEY_ID")
  required!("AWS_SECRET_ACCESS_KEY")

  config :huddlz, :storage, bucket: required!("BUCKET_NAME")

  cors_origins =
    "CORS_ORIGINS"
    |> optional("#{scheme}://#{host}")
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))

  config :huddlz, :cors_origins, cors_origins
end
