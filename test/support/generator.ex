defmodule Huddlz.Generator do
  @moduledoc """
  Generators for creating test data.
  """
  use Ash.Generator

  alias Huddlz.Accounts.{ApiKey, User}
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl

  def expired_api_key(owner, name) do
    key =
      Ash.create!(ApiKey, %{name: name, expires_at: DateTime.add(DateTime.utc_now(), 1, :day)},
        actor: owner
      )

    Ash.Seed.update!(key, %{expires_at: DateTime.add(DateTime.utc_now(), -1, :day)})
  end

  @doc """
  Create a user with given attributes.
  By default, users are confirmed. Pass confirmed_at: nil for unconfirmed users.
  """
  def user(opts \\ []) do
    # Default role to :user if not specified
    default_opts = [role: :user]
    merged_opts = Keyword.merge(default_opts, opts)

    seed_generator(
      %User{
        email: StreamData.repeatedly(fn -> Faker.Internet.email() end),
        display_name: StreamData.repeatedly(fn -> Faker.Person.name() end),
        confirmed_at: DateTime.utc_now()
      },
      overrides: merged_opts
    )
  end

  @doc """
  Create a user with password authentication.
  """
  def user_with_password(opts \\ []) do
    password = opts[:password] || "Password123!"

    changeset_generator(
      User,
      :register_with_password,
      defaults: [
        email: StreamData.repeatedly(fn -> Faker.Internet.email() end),
        display_name: StreamData.repeatedly(fn -> Faker.Person.name() end),
        password: password,
        password_confirmation: password,
        legal_acceptance: true
      ],
      overrides: Keyword.drop(opts, [:password])
    )
  end

  @doc """
  Create a group membership with given attributes.
  """
  def group_member(opts \\ []) do
    actor =
      opts[:actor] ||
        once(:default_actor, fn ->
          generate(user(role: opts[:actor_role] || :admin))
        end)

    group_id =
      opts[:group_id] ||
        once(:default_group_id, fn ->
          generate(group()).id
        end)

    user_id =
      opts[:user_id] ||
        once(:default_user_id, fn ->
          generate(user(role: :regular)).id
        end)

    changeset_generator(
      GroupMember,
      :add_member,
      defaults: [
        role: "member",
        group_id: group_id,
        user_id: user_id
      ],
      overrides: opts,
      actor: actor
    )
  end

  @doc """
  Create a group and add the given members in one call.

  Collapses the common "owner → group → add each member" setup into a single
  helper. Returns `{group, group_members}` so callers can pattern-match or
  discard the membership records.

  Options:

    * `:owner` — the `%User{}` that owns the group (acts as actor for group
      creation and membership additions). Defaults to a freshly generated
      `:user`-role user.
    * `:group` — keyword list merged into the underlying `group/1` call
      (`is_public`, `name`, `description`, etc.). `:owner_id` and `:actor`
      are derived from `:owner` automatically.
    * `:members` — list of `%{user: %User{}, role: :member | :organizer | :owner}`
      maps describing memberships to create. Defaults to `[]`.

  ## Examples

      {public_group, _members} =
        generate_group_with_members(
          owner: owner,
          group: [is_public: true, name: "Public Group"],
          members: [
            %{user: organizer, role: :organizer},
            %{user: regular_member, role: :member}
          ]
        )
  """
  def generate_group_with_members(opts \\ []) do
    owner = opts[:owner] || generate(user(role: :user))

    group_opts =
      (opts[:group] || [])
      |> Keyword.put_new(:is_public, true)
      |> Keyword.put(:owner_id, owner.id)
      |> Keyword.put(:actor, owner)

    group_record = generate(group(group_opts))

    members =
      for %{user: member_user, role: role} <- opts[:members] || [] do
        generate(
          group_member(
            group_id: group_record.id,
            user_id: member_user.id,
            role: role,
            actor: owner
          )
        )
      end

    {group_record, members}
  end

  @doc """
  Create a group with given attributes.
  """
  def group(opts \\ []) do
    # The action infers owner from actor; if a test passes owner_id, treat it
    # as a hint that the actor should match that user.
    actor =
      opts[:actor] ||
        case opts[:owner_id] do
          nil ->
            once(:default_actor, fn ->
              generate(user(role: opts[:actor_role] || :user))
            end)

          owner_id ->
            Ash.get!(Huddlz.Accounts.User, owner_id, authorize?: false)
        end

    changeset_generator(
      Group,
      :create_group,
      defaults: [
        name:
          StreamData.repeatedly(fn ->
            "#{Faker.Company.name()} #{System.unique_integer([:positive])}"
          end),
        description: StreamData.repeatedly(fn -> Faker.Lorem.paragraph(2..3) end),
        location: "Test Location",
        time_zone: "America/New_York",
        latitude: 29.9012,
        longitude: -81.3124,
        is_public: true,
        # Pin to nil so GenerateSlug derives the slug from the name. Otherwise
        # the public `:slug` argument on :create_group falls into Ash's optional
        # input bucket and StreamData randomly emits :utf8 strings (CJK,
        # private-use), which become URL-encoded slugs and break meta/URL
        # assertions.
        slug: nil
      ],
      overrides: Keyword.drop(opts, [:owner_id, :actor, :actor_role]),
      actor: actor
    )
  end

  @doc """
  Connect a place for a group: a Slack channel unless told otherwise, with
  no social schedule yet. The actor must be the group's owner.
  """
  def social_connection(opts \\ []) do
    actor =
      opts[:actor] ||
        once(:default_actor, fn ->
          generate(user(role: :user))
        end)

    group_id =
      opts[:group_id] ||
        once(:default_group_id, fn ->
          generate(group(actor: actor, is_public: true)).id
        end)

    changeset_generator(
      Huddlz.Communities.SocialConnection,
      :connect,
      defaults: [
        group_id: group_id,
        kind: :slack,
        workspace_name: "Test Workspace",
        discord_guild_id: nil,
        discord_channel_id: nil,
        channel_name: "#general",
        webhook_url: "https://hooks.slack.com/services/T000/B000/test",
        moments: [],
        opening_line: nil
      ],
      overrides: Keyword.drop(opts, [:actor, :group_id]),
      actor: actor
    )
  end

  @doc """
  Create a group location with given attributes.
  """
  def group_location(opts \\ []) do
    actor =
      opts[:actor] ||
        once(:default_actor, fn ->
          generate(user(role: :user))
        end)

    group_id =
      opts[:group_id] ||
        once(:default_group_id, fn ->
          generate(group(actor: actor)).id
        end)

    changeset_generator(
      Huddlz.Communities.GroupLocation,
      :create,
      defaults: [
        name: StreamData.repeatedly(fn -> Faker.Company.name() end),
        place_id: nil,
        address:
          StreamData.repeatedly(fn ->
            Faker.Address.street_address() <> ", " <> Faker.Address.city() <> ", TX"
          end),
        latitude: 30.27,
        longitude: -97.74,
        time_zone: "America/Chicago",
        group_id: group_id
      ],
      overrides: opts,
      actor: actor
    )
  end

  @doc """
  Create a past huddl using seed_generator (bypasses validations).
  Use this for creating test data with past dates.
  """
  def past_huddl(opts \\ []) do
    # Default group_id and creator_id if not provided
    group_id =
      opts[:group_id] ||
        once(:default_group_id, fn ->
          generate(group()).id
        end)

    creator_id =
      opts[:creator_id] ||
        once(:default_creator_id, fn ->
          generate(user(role: :user)).id
        end)

    # Default to 2 days ago
    default_starts_at = DateTime.add(DateTime.utc_now(), -2, :day)
    default_ends_at = DateTime.add(default_starts_at, 2, :hour)

    seed_generator(
      %Huddl{
        title: StreamData.repeatedly(fn -> Faker.Company.bs() end),
        description: StreamData.repeatedly(fn -> Faker.Lorem.paragraph(2..3) end),
        starts_at: default_starts_at,
        ends_at: default_ends_at,
        time_zone: "America/New_York",
        event_type: :in_person,
        physical_location: StreamData.repeatedly(fn -> Faker.Address.street_address() end),
        virtual_link: nil,
        is_private: false,
        thumbnail_url:
          StreamData.repeatedly(fn ->
            "https://placehold.co/600x400/#{random_hex_color()}/FFFFFF?text=Past+Huddl"
          end),
        group_id: group_id,
        creator_id: creator_id
      },
      overrides: seeded_lifecycle(opts, default_starts_at)
    )
  end

  @doc """
  Record that a person held an RSVP for a huddl that has already ended.

  Attendance closes when a huddl ends, so history is written as the stored
  record rather than through the `:rsvp` action.
  """
  def attended!(huddl, user) do
    Huddlz.Communities.HuddlAttendee
    |> Ash.Changeset.for_create(:rsvp, %{huddl_id: huddl.id, user_id: user.id})
    |> Ash.create!(authorize?: false)
  end

  @doc """
  Give a person an RSVP: through the `:rsvp` action while the huddl is open,
  as stored history (`attended!/2`) once it has ended.
  """
  def hold_rsvp!(huddl, user) do
    if DateTime.after?(huddl.ends_at, DateTime.utc_now()) do
      Huddlz.Communities.rsvp_huddl!(huddl, actor: user)
    else
      attended!(huddl, user)
    end
  end

  @doc """
  Withdraw a person's RSVP: through the `:cancel_rsvp` action while the huddl
  is open, as stored history once it has ended (a cancellation that happened
  before the end).
  """
  def withdraw_rsvp!(huddl, user) do
    if DateTime.after?(huddl.ends_at, DateTime.utc_now()) do
      Huddlz.Communities.cancel_rsvp_huddl!(huddl, actor: user)
    else
      huddl.id
      |> Huddlz.Communities.check_user_rsvp!(actor: user)
      |> List.first()
      |> Ash.Changeset.for_destroy(:cancel_rsvp, %{}, actor: user)
      |> Ash.destroy!(authorize?: false)
    end
  end

  @doc """
  Create a huddl with random data.
  """
  def huddl(opts \\ []) do
    # Callers pass a keyword list or a map.
    series = series_argument(opts[:huddl_template_id])
    opts = Enum.reject(opts, &match?({:huddl_template_id, _}, &1))

    creator_id =
      opts[:creator_id] ||
        once(:default_creator_id, fn ->
          generate(user(role: :user)).id
        end)

    # creator_id is no longer an accepted input — the :create action derives
    # the creator from the actor. Author the huddl as the requested creator by
    # using them as the actor (unless an explicit actor is given).
    actor =
      opts[:actor] || Ash.get!(User, creator_id, authorize?: false)

    group_id =
      opts[:group_id] ||
        once(:default_group_id, fn ->
          owner = generate(user(role: :user))
          generate(group(owner_id: owner.id, is_public: true, actor: owner)).id
        end)

    # Physical huddlz take their address and time zone from an address book
    # location, so give in-person and hybrid huddlz one unless told otherwise.
    group_location_id =
      case opts[:event_type] || :in_person do
        :virtual -> nil
        _physical -> opts[:group_location_id] || address_book_location_id(group_id)
      end

    # Generate random dates in the future using the new virtual argument pattern
    days_ahead = :rand.uniform(30)
    hours_duration = :rand.uniform(4)

    # Calculate date and time for the new virtual arguments
    future_date = Date.add(Date.utc_today(), days_ahead)
    start_time = ~T[14:00:00]
    duration_minutes = hours_duration * 60

    # Generate a thumbnail URL
    thumbnail_url =
      "https://placehold.co/600x400/#{random_hex_color()}/FFFFFF?text=Huddl"

    changeset_generator(
      Huddl,
      :create,
      defaults: [
        title: StreamData.repeatedly(fn -> Faker.Company.bs() end),
        description: StreamData.repeatedly(fn -> Faker.Lorem.paragraph(2..3) end),
        # Use virtual arguments instead of starts_at/ends_at
        date: future_date,
        start_time: start_time,
        duration_minutes: duration_minutes,
        thumbnail_url: thumbnail_url,
        group_id: group_id,
        event_type: :in_person,
        group_location_id: group_location_id,
        is_private: false,
        is_recurring: false,
        max_attendees: nil,
        copied_from_id: nil,
        draft: false
      ],
      overrides: opts,
      private_arguments: series,
      actor: actor
    )
  end

  # Which series a huddl belongs to is not an input to creating one; the
  # series code names it privately. A fixture placed in an existing series
  # does the same.
  defp series_argument(nil), do: %{}
  defp series_argument(template_id), do: %{series_template_id: template_id}

  @doc """
  Today's date in Eastern time, the zone every generated group and huddl uses.
  Tests that build schedules relative to today must use this rather than
  `Date.utc_today/0`, which is a day ahead for four hours each evening.
  """
  def eastern_today, do: DateTime.now!("America/New_York") |> DateTime.to_date()

  @doc """
  Returns the id of a seeded "123 Main St" address book location for the
  group, creating it on first use. Seeded, so no organizer actor is needed.
  """
  def address_book_location_id(group_id) do
    alias Huddlz.Communities.GroupLocation
    require Ash.Query
    group = Ash.get!(Group, group_id, authorize?: false)

    GroupLocation
    |> Ash.Query.filter(group_id == ^group_id and name == "Main Street")
    |> Ash.Query.limit(1)
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %GroupLocation{} = location} ->
        location.id

      _missing ->
        Ash.Seed.seed!(GroupLocation, %{
          name: "Main Street",
          address: "123 Main St, Anytown, USA",
          latitude: 29.9012,
          longitude: -81.3124,
          time_zone: group.time_zone,
          group_id: group_id
        }).id
    end
  end

  @doc """
  Generate a host and multiple huddlz.
  """
  def host_with_huddlz(email \\ nil, count \\ 3, huddl_opts \\ []) do
    email = email || Faker.Internet.email()

    host =
      user(email: email, role: :user)
      |> generate()

    # Create a public group for the host
    public_group = generate(group(owner_id: host.id, is_public: true, actor: host))

    huddlz =
      huddl(
        Keyword.merge(
          [
            creator_id: host.id,
            group_id: public_group.id,
            is_private: false,
            actor: host
          ],
          huddl_opts
        )
      )
      |> generate_many(count)

    {host, huddlz}
  end

  @doc """
  Create a huddl at a specific location using seed_generator (bypasses geocoding).
  Pass latitude and longitude directly.
  """
  def huddl_at_location(opts \\ []) do
    group_id =
      opts[:group_id] ||
        once(:default_group_id, fn ->
          generate(group()).id
        end)

    creator_id =
      opts[:creator_id] ||
        once(:default_creator_id, fn ->
          generate(user(role: :user)).id
        end)

    days_ahead = :rand.uniform(30)
    default_starts_at = DateTime.add(DateTime.utc_now(), days_ahead, :day)
    default_ends_at = DateTime.add(default_starts_at, 2, :hour)

    seed_generator(
      %Huddl{
        title: StreamData.repeatedly(fn -> Faker.Company.bs() end),
        description: StreamData.repeatedly(fn -> Faker.Lorem.paragraph(2..3) end),
        starts_at: default_starts_at,
        ends_at: default_ends_at,
        time_zone: "America/New_York",
        event_type: :in_person,
        physical_location: "123 Main St, Anytown, USA",
        is_private: false,
        group_id: group_id,
        creator_id: creator_id
      },
      overrides: seeded_lifecycle(opts, default_starts_at)
    )
  end

  # A seeded huddl was published before it started unless it is a draft
  # (`draft: true`); `cancelled: true` calls it off as well.
  defp seeded_lifecycle(opts, default_starts_at) do
    {draft?, opts} = Keyword.pop(opts, :draft, false)
    {cancelled?, opts} = Keyword.pop(opts, :cancelled, false)
    now = DateTime.utc_now()
    earliest = Enum.min([opts[:starts_at] || default_starts_at, now], DateTime)

    opts
    |> Keyword.put_new(:published_at, if(!draft?, do: DateTime.add(earliest, -1, :day)))
    |> Keyword.put_new(:cancelled_at, if(cancelled?, do: now))
  end

  # Helper function to generate random hex color
  defp random_hex_color do
    ["3D8BFD", "6610F2", "6F42C1", "D63384", "DC3545", "FD7E14", "FFC107", "198754"]
    |> Enum.random()
  end
end
