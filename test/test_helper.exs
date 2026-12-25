# Each database test owns a connection until its sandbox is stopped. The
# scheduler-based default can exceed the pool on machines with many cores.
max_cases = min(System.schedulers_online() * 2, Keyword.fetch!(Huddlz.Repo.config(), :pool_size))
Mimic.copy(AshPostgres.DataLayer)
Mimic.copy(Joken.CurrentTime.OS)
ExUnit.start(capture_log: true, max_cases: max_cases)
Ecto.Adapters.SQL.Sandbox.mode(Huddlz.Repo, :manual)

# Set up global geocoding stub so all tests can create groups/huddlz
# without needing explicit Mox expectations. Individual tests can override
# with Mox.expect/3 or Mox.stub/3.
Mox.stub_with(Huddlz.MockGeocoding, Huddlz.GeocodingStub)

# The iOS push client signs its requests; give the run a throwaway key.
{_, signing_key} = JOSE.JWK.to_pem(JOSE.JWK.generate_key({:ec, "P-256"}))
apns = Application.fetch_env!(:huddlz, :apns)
Application.put_env(:huddlz, :apns, Keyword.put(apns, :private_key, signing_key))
