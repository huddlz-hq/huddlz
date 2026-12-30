# huddlz

huddlz is a service that helps organizers and communities bring people
together in person. This repository contains the application source and
documentation for contributors and readers.

## Documentation

### Project direction

- [Vision](docs/vision.md) describes the project's purpose, values, and goals.
- [Domain model and access rules](docs/domain-model-and-access-rules.md)
  documents the domain model and permissions.

### Domain and feature specifications

- [Email notifications](docs/notifications.md) specifies notification
  categories, triggers, and delivery rules.
- [Discovery API](docs/api-discovery.md) documents discovery ordering.
- [API follow-ups](docs/api-followups.md) records deferred work for the
  JSON:API and GraphQL surfaces.

### Contributing

- [Testing](docs/testing.md) explains the project's test-first development
  approach.
- [Commit style](docs/commit-style.md) contains the commit-message guidelines.

## Local development

Install `vips` and the language runtimes defined in
[`.mise.toml`](.mise.toml), then run:

```sh
mise install
mix setup
mix phx.server
```

`mix setup` creates local environment files from the checked-in examples when
needed. Run the test suite with `mix test`.

Groups can connect a Slack or Discord channel for huddlz to post to. That
needs an app registered on each platform; `scripts/social_setup.sh` walks
through both consoles and records the client ids and secrets for development
(`.dev.env`) or production (Fly secrets).

Push notifications to the iOS app need an APNs key from the Apple Developer
account, in `APNS_KEY_ID`, `APNS_TEAM_ID` and `APNS_PRIVATE_KEY`. Without them
the server sends no pushes. See
[docs/notifications.md](docs/notifications.md#push-notifications).

## Maintenance mode

Set the environment variable `MAINTENANCE_MODE=true` and restart huddlz when
nothing may write to the database, such as while moving to a new one. Every
page shows a "right back" message, background jobs stop, and huddlz doesn't
connect to the database. Set it to `false` and restart to go back to normal.

Don't deploy while it's on: a deploy still runs database migrations.

## Working with coding agents

We use [Matt Pocock's skills](https://github.com/mattpocock/skills) in huddlz.
If you work with a coding agent, follow his
[installation guide](https://github.com/mattpocock/skills#installation-30-second-setup)
to install the skills for your agent. The skills aren't bundled in this repo;
our project-specific guidance lives in [AGENTS.md](AGENTS.md).

## License

The source is licensed under the [Business Source License 1.1](LICENSE.md).
Review the license for the applicable use restrictions and change-license
terms.
