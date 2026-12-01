# Loaded only by mix test.browser.
ExUnit.start(capture_log: true, max_cases: 1)
# Browser contexts close after scenario processes exit. Keep their shared
# storage and location fixtures available through the final LiveView update.
Mox.set_mox_global()
Mox.stub_with(Huddlz.MockGeocoding, Huddlz.GeocodingStub)
Mox.stub_with(Huddlz.MockPlaces, Huddlz.PlacesStub)
Mox.stub_with(Huddlz.MockStorage, Huddlz.Storage.Local)
Huddlz.Test.MoxHelpers.stub_places_autocomplete(%{"saint" => [:saint_augustine]})
Huddlz.Test.MoxHelpers.stub_place_details(:defaults)

Ecto.Adapters.SQL.Sandbox.mode(Huddlz.Repo, :manual)

System.put_env("PLAYWRIGHT_BROWSERS_PATH", Path.expand("_build/browser/browsers"))
Application.put_env(:phoenix_test, :otp_app, :huddlz)
Application.put_env(:phoenix_test, :base_url, HuddlzWeb.Endpoint.url())

Application.put_env(:phoenix_test, :playwright,
  browser_context_opts: [timezone_id: "America/New_York"],
  browser_pools: [[id: :default_pool, size: 1]],
  screenshot: true,
  screenshot_dir: "_build/browser/screenshots",
  trace: true,
  trace_dir: "_build/browser/traces"
)

{:ok, _} = PhoenixTest.Playwright.Supervisor.start_link()
