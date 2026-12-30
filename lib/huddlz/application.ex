defmodule Huddlz.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    :ok = Huddlz.JobRecovery.attach()
    Huddlz.ImageProcessing.configure_libvips()

    children = [
      HuddlzWeb.Telemetry,
      Huddlz.Repo,
      Huddlz.Storage.ImageUpload,
      {DNSCluster, query: Application.get_env(:huddlz, :dns_cluster_query) || :ignore},
      # Before the jobs that need it, so it is still there while they finish.
      Huddlz.Notifications.Apns.ProviderToken,
      {Oban,
       AshOban.config(
         Application.fetch_env!(:huddlz, :ash_domains),
         Application.fetch_env!(:huddlz, Oban)
       )},
      {Phoenix.PubSub, name: Huddlz.PubSub},
      {Huddlz.RateLimit, clean_period: :timer.minutes(1)},
      Huddlz.Accounts.ActiveDays,
      # Start a worker by calling: Huddlz.Worker.start_link(arg)
      # {Huddlz.Worker, arg},
      # Start to serve requests, typically the last entry
      HuddlzWeb.Endpoint,
      {AshAuthentication.Supervisor, [otp_app: :huddlz]},
      {Absinthe.Subscription, HuddlzWeb.Endpoint},
      AshGraphql.Subscription.Batcher,
      # For `Huddlz.SeeThrough`. Last, so a stopping server finishes this first, while the
      # page can still hear how it went and everything it needs is running.
      {Task.Supervisor, name: Huddlz.TaskSupervisor}
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Huddlz.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def stop(_state), do: Huddlz.JobRecovery.detach()

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    HuddlzWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
