import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Public-user email in tests: collect into the process mailbox so specs can
# assert with Swoosh.TestAssertions. No real delivery, no API client.
config :arcada, Arcada.Mailer, adapter: Swoosh.Adapters.Test
config :arcada, Arcada.DigestMailer, adapter: Swoosh.Adapters.Test
config :swoosh, :api_client, false

# Disable the signup timing gate — tests submit the form instantly.
config :arcada, :signup_min_fill_ms, 0

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :arcada, Arcada.Repo,
  username: System.get_env("DATABASE_USER", "postgres"),
  password: System.get_env("DATABASE_PASS", "postgres"),
  hostname: System.get_env("DATABASE_HOST", "localhost"),
  port: String.to_integer(System.get_env("DATABASE_PORT", "5432")),
  database: "arcada_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :arcada, ArcadaWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "J1OlT97z3XUQXDGXBheRqA1aggKcWeF5CW0aomOkUWJhTDC29Cig0R/Gh91ejK8b",
  server: false

# Oban: don't run jobs/plugins during tests; use Oban.Testing helpers instead.
config :arcada, Oban, testing: :inline

# Search ranking tweaks off by default in tests (merges over config.exs, leaving
# recency_beta intact): the relevance floor and recency boost each get their own
# focused tests that enable them explicitly, so the rest of the suite ranks on pure
# relevance and stays unaffected by the prod-tuned defaults.
config :arcada, Arcada.Search, relevance_ratio: 0.0, recency_beta: 0.0

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Phoenix.ConnTest requests use the host www.example.com; treat it as the
# private host so not-yet-public pages render in tests.
config :arcada, :private_hosts, ["www.example.com"]
