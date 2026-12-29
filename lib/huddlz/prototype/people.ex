defmodule Huddlz.Prototype.People do
  @moduledoc """
  PROTOTYPE. The made-up people, group and huddl everything happens around.
  `set_the_scene/0` can run again at any time: it puts everyone back where
  they started.
  """

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.{Group, GroupLocation, GroupMember, Huddl, HuddlAttendee}

  require Ash.Query

  @cast [
    {"maya", "Maya Okafor", "organizer", :user, :organizer, :going},
    {"sam", "Sam Rivera", "going", :user, :member, :going},
    {"theo", "Theo Brandt", "going", :user, :member, :going},
    {"rosa", "Rosa Lind", "going", :user, nil, :going},
    {"priya", "Priya Nair", "on the waitlist", :user, :member, :waiting},
    {"jo", "Jo Whitaker", "not going", :user, nil, nil},
    {"admin", "Admin", "huddlz staff", :admin, nil, nil}
  ]

  @title "Catan & coffee night"

  def cast do
    people = Map.new(everyone(), &{to_string(&1.email), &1})

    for {key, _name, part, _role, _membership, _spot} <- @cast,
        user = people[email(key)],
        do: %{key: key, part: part, user: user}
  end

  def get(key), do: Enum.find(cast(), &(&1.key == key))

  def huddl do
    Huddl
    |> Ash.Query.filter(title == @title)
    |> Ash.Query.load(:group)
    |> Ash.read_first!(authorize?: false)
  end

  def set_the_scene do
    people = Map.new(@cast, fn {key, name, _, role, _, _} -> {key, person(key, name, role)} end)
    huddl = huddl() || schedule(people["maya"])

    for {key, _, _, _, membership, spot} <- @cast, key != "maya" do
      place(huddl, people[key], membership, spot)
    end

    forget_notifications(Map.values(people))
    :ok
  end

  # Scheduling the huddl told people things; they start with a clean slate.
  defp forget_notifications(people) do
    ids = Enum.map(people, & &1.id)

    Task.start(fn ->
      Process.sleep(1500)

      Huddlz.Notifications.Notification
      |> Ash.Query.filter(user_id in ^ids)
      |> Ash.read!(authorize?: false)
      |> Enum.each(&Huddlz.Repo.delete!/1)

      Swoosh.Adapters.Local.Storage.Memory.delete_all()
    end)
  end

  defp person(key, name, role) do
    existing = User |> Ash.Query.filter(email == ^email(key)) |> Ash.read_one!(authorize?: false)

    existing ||
      Ash.Seed.seed!(User, %{
        email: email(key),
        display_name: name,
        role: role,
        confirmed_at: DateTime.utc_now(),
        hashed_password: Bcrypt.hash_pwd_salt("Password123!")
      })
  end

  defp schedule(maya) do
    group =
      Group
      |> Ash.Changeset.for_create(
        :create_group,
        %{
          name: "Lakeside Board Games",
          description:
            "Board games by the lake, every other Saturday. New players are always welcome.",
          location: "Burlington, VT",
          latitude: 44.4759,
          longitude: -73.2121,
          time_zone: "America/New_York",
          is_public: true
        },
        actor: maya
      )
      |> Ash.create!()

    library =
      Ash.Seed.seed!(GroupLocation, %{
        name: "Lakeside Library",
        address: "Lakeside Library, 40 Lake Street, Burlington, VT",
        latitude: 44.4759,
        longitude: -73.2121,
        time_zone: "America/New_York",
        group_id: group.id
      })

    Huddl
    |> Ash.Changeset.for_create(
      :create,
      %{
        title: @title,
        description:
          "Three tables, two copies of Catan and good coffee. New players are welcome: come at six and we'll teach you while the regulars set up.",
        event_type: :in_person,
        starts_at: next_saturday_evening(),
        ends_at: DateTime.add(next_saturday_evening(), 3, :hour),
        max_attendees: 4,
        group_id: group.id,
        group_location_id: library.id
      },
      actor: maya
    )
    |> Ash.create!()

    huddl()
  end

  # Straight into the tables, so starting over tells nobody anything.
  defp place(huddl, user, membership, spot) do
    remove(HuddlAttendee |> Ash.Query.filter(huddl_id == ^huddl.id and user_id == ^user.id))
    remove(GroupMember |> Ash.Query.filter(group_id == ^huddl.group_id and user_id == ^user.id))

    if membership do
      Ash.Seed.seed!(GroupMember, %{
        group_id: huddl.group_id,
        user_id: user.id,
        role: membership
      })
    end

    if spot do
      Ash.Seed.seed!(HuddlAttendee, %{
        huddl_id: huddl.id,
        user_id: user.id,
        waitlisted_at: if(spot == :waiting, do: DateTime.utc_now())
      })
    end
  end

  defp remove(query) do
    for row <- Ash.read!(query, authorize?: false), do: Huddlz.Repo.delete!(row)
  end

  defp next_saturday_evening do
    today = DateTime.now!("America/New_York") |> DateTime.to_date()
    saturday = Date.add(today, Integer.mod(6 - Date.day_of_week(today), 7) + 7)

    saturday
    |> DateTime.new!(~T[18:00:00], "America/New_York")
    |> DateTime.shift_zone!("Etc/UTC")
  end

  defp everyone do
    emails = Enum.map(@cast, &email(elem(&1, 0)))

    User
    |> Ash.Query.filter(email in ^emails)
    |> Ash.Query.load(:current_profile_picture_url)
    |> Ash.read!(authorize?: false)
  end

  defp email(key), do: "#{key}@example.com"
end
