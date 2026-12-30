defmodule Huddlz.MixProject do
  use Mix.Project

  def project do
    browser_tests? = System.get_env("HUDDLZ_BROWSER_TEST") == "1"

    [
      app: :huddlz,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      consolidate_protocols: Mix.env() != :dev,
      aliases: aliases(),
      test_paths: if(browser_tests?, do: ["test/browser"], else: ["test"]),
      test_load_filters:
        if(browser_tests?, do: [~r/_test\.exs$/], else: [~r/^test\/(?!browser\/).*_test\.exs$/]),
      deps: deps(),
      listeners: [Phoenix.CodeReloader],
      test_ignore_filters:
        [
          ~r/features\/step_definitions/,
          ~r/features\/support/,
          ~r/browser\/(steps|support)/
        ] ++ if(browser_tests?, do: [], else: [~r/browser/]),
      usage_rules: usage_rules(),
      # assent's fix (0.3.2) needs ash_authentication 5.x. The advisory covers the
      # Sign in with Apple callback; we only use the password strategy. Remove this
      # when moving to ash_authentication 5.x.
      hex: [ignore_advisories: ["EEF-CVE-2026-117656"]]
    ]
  end

  def cli do
    [
      preferred_envs: [
        "test.watch": :test,
        precommit: :test,
        "test.browser": :test
      ]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Huddlz.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp usage_rules do
    [
      file: "AGENTS.md",
      usage_rules: [:usage_rules],
      skills: [
        location: ".agents/skills",
        build: [
          "ash-framework": [
            description:
              "Use when working with Ash Framework or any extension (AshPostgres, AshPhoenix, AshGraphql, AshJsonApi, AshOban, AshAuthentication).",
            usage_rules: [:ash, ~r/^ash_/]
          ],
          "phoenix-framework": [
            description:
              "Use when working with Phoenix, LiveView, templates, routing, Ecto integration, and HTML helpers.",
            usage_rules: [:phoenix]
          ]
        ],
        deps: [:igniter]
      ]
    ]
  end

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:absinthe_phoenix, "~> 2.0"},
      {:ash_ai, "~> 1.5 and >= 1.5.1"},
      {:open_api_spex, "~> 3.0"},
      {:ash_graphql, "~> 1.0"},
      {:ash_json_api, "~> 1.0"},
      {:oban, "~> 2.0"},
      {:ash_oban, "~> 0.6"},
      {:ash_rate_limiter, "~> 2.0"},
      {:hammer, "~> 7.0"},
      {:usage_rules, "~> 1.0 and >= 1.2.8", only: [:dev]},
      {:bcrypt_elixir, "~> 3.0"},
      {:ash_ops, "~> 0.3"},
      {:mix_test_watch, "~> 1.0", only: [:dev, :test], runtime: false},
      {:picosat_elixir, "~> 0.2"},
      {:ash_authentication_phoenix, "~> 2.0"},
      {:ash_postgres, "~> 2.0"},
      {:ash_paper_trail, "~> 0.8.0"},
      {:ash_phoenix, "~> 2.0"},
      {:sourceror, "~> 1.8", only: [:dev, :test]},
      {:ash, "~> 3.34"},
      {:ash_archival, "~> 2.0"},
      {:igniter, "~> 0.5", only: [:dev, :test]},
      {:faker_fork, "~> 0.19", only: [:dev, :test]},
      {:phoenix, "~> 1.8"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.10"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.1"},
      {:floki, "~> 0.38", only: :test},
      {:phoenix_live_dashboard, "~> 0.9"},
      {:esbuild, "~> 0.9", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:swoosh, "~> 1.16"},
      {:multipart, "~> 0.4"},
      {:ical, "~> 3.2"},
      {:idna, "~> 7.1 or ~> 8.0"},
      {:eqrcode, "~> 0.3.0"},
      {:req, "~> 0.5"},
      {:req_s3, "~> 0.2"},
      {:nimble_pool, "~> 1.2"},
      {:image, "~> 1.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.1.0"},
      {:tzdata, "~> 1.1"},
      {:jason, "~> 1.2"},
      {:jose, "~> 1.11"},
      {:dns_cluster, "~> 0.3"},
      {:bandit, "~> 1.5"},
      {:corsica, "~> 2.1"},
      {:cucumber, "~> 1.3", only: [:dev, :test]},
      {:mimic, "~> 2.5", only: :test},
      {:mox, "~> 1.0", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:phoenix_test, "~> 0.12", only: :test},
      {:phoenix_test_playwright, "~> 0.19.0", only: :test, runtime: false},
      {:slugify, "~> 1.3"},
      {:remote_ip, "~> 1.1"},
      {:envious, "~> 1.0"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: [
        "cmd --shell cp -n .dev.env.example .dev.env 2>/dev/null || true",
        "cmd --shell cp -n .test.env.example .test.env 2>/dev/null || true",
        "deps.get",
        "ash.setup",
        "assets.setup",
        "assets.build",
        "run priv/repo/seeds.exs",
        "run priv/repo/dev_seeds.exs"
      ],
      "ecto.setup": [
        "ecto.create",
        "ecto.migrate",
        "run priv/repo/seeds.exs",
        "run priv/repo/dev_seeds.exs"
      ],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ash.setup --quiet", "test"],
      "test.browser": [
        "assets.build",
        "cmd env HUDDLZ_BROWSER_TEST=1 MIX_ENV=test mix test"
      ],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["tailwind huddlz", "esbuild huddlz"],
      "assets.deploy": [
        "tailwind huddlz --minify",
        "esbuild huddlz --minify",
        "phx.digest"
      ],
      precommit: [
        "compile --warnings-as-errors",
        "format",
        "deps.unlock --unused",
        "test",
        "credo --strict"
      ]
    ]
  end
end
