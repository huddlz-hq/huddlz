defmodule HuddlzWeb.HuddlLiveTest do
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Generator
  import Mox
  import Phoenix.LiveViewTest

  alias AshPostgres.DataLayer

  setup :verify_on_exit!

  describe "Huddl listing" do
    setup do
      # Create a public group with a verified owner for all tests
      host = generate(user(role: :user))
      public_group = generate(group(is_public: true, owner_id: host.id, actor: host))

      %{host: host, public_group: public_group}
    end

    test "displays huddlz on the homepage", %{conn: conn, host: host, public_group: public_group} do
      public_huddl =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Public Huddl Test",
            actor: host
          )
        )

      conn
      |> visit("/discover")
      |> assert_has("input[placeholder='Search huddlz']")
      |> assert_has("h3", text: public_huddl.title)
    end

    test "renders huddl cards with v3 cover", %{
      conn: conn,
      host: host,
      public_group: public_group
    } do
      generate(
        huddl(
          group_id: public_group.id,
          creator_id: host.id,
          is_private: false,
          actor: host
        )
      )

      conn
      |> visit("/discover")
      |> assert_has(".grid .card .card-cover")
    end

    test "shows the group's initials when a huddl has no image, and the image when it does", %{
      conn: conn,
      host: host
    } do
      group =
        generate(group(name: "Phoenix Elixir Listing Meetup", owner_id: host.id, actor: host))

      bare =
        generate(huddl(group_id: group.id, creator_id: host.id, is_private: false, actor: host))

      pictured =
        generate(huddl(group_id: group.id, creator_id: host.id, is_private: false, actor: host))

      Huddlz.Communities.HuddlCoverImage
      |> Ash.Changeset.for_create(:create, %{
        filename: "cover.jpg",
        content_type: "image/jpeg",
        size_bytes: 123,
        storage_path: "/uploads/huddl_cover_images/#{pictured.id}/cover.jpg",
        thumbnail_path: "/uploads/huddl_cover_images/#{pictured.id}/cover_thumb.jpg",
        huddl_id: pictured.id
      })
      |> Ash.create!(authorize?: false)

      bare_card = ~s(.card[href="/groups/#{group.slug}/huddlz/#{bare.id}"])
      pictured_card = ~s(.card[href="/groups/#{group.slug}/huddlz/#{pictured.id}"])

      conn
      |> visit("/discover")
      |> assert_has("#{bare_card} .card-cover-fallback", text: "PE", exact: true)
      |> refute_has("#{bare_card} .cover-image")
      |> assert_has("#{pictured_card} #huddl-card-cover-#{pictured.id}.cover-image")
      |> refute_has("#{pictured_card} .card-cover-fallback")
    end

    test "searches huddlz by title", %{conn: conn, host: host, public_group: public_group} do
      _elixir_huddl =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Elixir Programming Workshop",
            description: "Learn functional programming",
            actor: host
          )
        )

      _python_huddl =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Python Data Science",
            description: "Data analysis with Python",
            actor: host
          )
        )

      conn
      |> visit("/discover?q=Elixir")
      # Should find the Elixir huddl
      |> assert_has("h3", text: "Elixir Programming Workshop")
      # Should not find the Python huddl
      |> refute_has("h3", text: "Python Data Science")
    end

    test "searches huddlz by description", %{conn: conn, host: host, public_group: public_group} do
      _huddl_with_description =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Tech Talk",
            description: "Advanced Elixir patterns and best practices",
            actor: host
          )
        )

      _other_huddl =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Coffee Chat",
            description: "Casual morning meetup",
            actor: host
          )
        )

      conn
      |> visit("/discover?q=Elixir+patterns")
      # Should find the huddl with matching description
      |> assert_has("h3", text: "Tech Talk")
      # Should not find the other huddl
      |> refute_has("h3", text: "Coffee Chat")
    end

    test "shows all huddlz when search is cleared", %{
      conn: conn,
      host: host,
      public_group: public_group
    } do
      # Create test data
      huddl1 =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Elixir Workshop",
            actor: host
          )
        )

      huddl2 =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "JavaScript Basics",
            actor: host
          )
        )

      # Initially both huddlz are visible.
      conn
      |> visit("/discover")
      |> assert_has("h3", text: huddl1.title)
      |> assert_has("h3", text: huddl2.title)

      # Searching for "Elixir" narrows to only the matching huddl.
      conn
      |> visit("/discover?q=Elixir")
      |> assert_has("h3", text: huddl1.title)
      |> refute_has("h3", text: huddl2.title)

      # Clearing the query brings everything back.
      conn
      |> visit("/discover")
      |> assert_has("h3", text: huddl1.title)
      |> assert_has("h3", text: huddl2.title)
    end

    test "shows 'No huddlz found' when search has no results", %{
      conn: conn,
      host: host,
      public_group: public_group
    } do
      generate(
        huddl(
          group_id: public_group.id,
          creator_id: host.id,
          is_private: false,
          title: "Elixir Workshop",
          actor: host
        )
      )

      conn
      |> visit("/discover?q=nonexistent12345")
      # Should show no results message
      |> assert_has("p", text: "No huddlz match this search")
    end

    test "search is case-insensitive", %{conn: conn, host: host, public_group: public_group} do
      _elixir_huddl =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Elixir Programming Workshop",
            date: Date.add(Date.utc_today(), 7),
            start_time: ~T[14:00:00],
            duration_minutes: 120,
            actor: host
          )
        )

      for query <- ["elixir", "ELIXIR", "Elixir", "eLiXiR"] do
        conn
        |> visit("/discover?q=" <> URI.encode_www_form(query))
        |> assert_has("h3", text: "Elixir Programming Workshop")
      end
    end

    test "partial search matches work", %{conn: conn, host: host, public_group: public_group} do
      _workshop_huddl =
        generate(
          huddl(
            group_id: public_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Elixir Programming Workshop",
            actor: host
          )
        )

      for query <- ["Eli", "Programming", "Work", "gram"] do
        conn
        |> visit("/discover?q=" <> URI.encode_www_form(query))
        |> assert_has("h3", text: "Elixir Programming Workshop")
      end
    end

    test "empty discover with no filters shows the soft 'no upcoming' copy", %{conn: conn} do
      # No huddlz created in this test — the page should not nudge users
      # toward Groups when there are simply no upcoming huddlz to show.
      conn
      |> visit("/discover")
      |> assert_has("p", text: "No upcoming huddlz right now.")
      |> refute_has("p", text: "Try Groups")
    end
  end

  describe "location search" do
    setup do
      host = generate(user(role: :user))
      public_group = generate(group(is_public: true, owner_id: host.id, actor: host))
      %{host: host, public_group: public_group}
    end

    test "selecting a location closes the autocomplete dropdown", %{
      conn: conn,
      host: host,
      public_group: public_group
    } do
      stub_places_autocomplete(%{"aus" => [:austin]})

      stub_place_details(%{
        "p1" => %{
          latitude: 30.2672,
          longitude: -97.7431,
          time_zone: "America/Chicago"
        }
      })

      generate(
        huddl(
          group_id: public_group.id,
          creator_id: host.id,
          is_private: false,
          title: "Austin Meetup",
          actor: host
        )
      )

      session = conn |> visit("/discover")
      view = session.view

      view
      |> element("#location-autocomplete-input")
      |> render_change(%{"location-autocomplete_search" => "aus"})

      render_async(view, 5_000)

      view |> element("[role='option']", "Austin") |> render_click()
      render_async(view, 5_000)

      # Location is active and the suggestions dropdown is closed.
      assert view |> element("[data-testid='location-display']") |> render() =~ "Austin, TX, USA"
      refute has_element?(view, "[role='option']")
    end

    test "discover URL with q + lat/lng renders search and location as active", %{conn: conn} do
      session =
        conn
        |> visit(
          "/discover?q=elixir&location=Austin%2C+TX&lat=30.2672&lng=-97.7431&time_zone=America%2FChicago&distance=25"
        )

      session
      |> assert_has("h1", text: "Results for")
      |> assert_has("input[name='q'][value='elixir']")
      |> assert_has("form#distance-filter-form[phx-change='distance_change']", count: 1)
      |> assert_has("#distance-filter-form input[type='range'][value='25']")
      |> assert_has(".filter-distance-value", text: "25 mi")
    end
  end

  describe "Groups scope (?scope=groups)" do
    setup do
      host = generate(user(role: :user))
      %{host: host}
    end

    test "lists public groups with the complete member count", %{conn: conn, host: host} do
      group =
        generate(group(is_public: true, owner_id: host.id, actor: host, name: "Elixir Club"))

      for _ <- 1..2 do
        member = generate(user(role: :user))
        generate(group_member(group_id: group.id, user_id: member.id, actor: host))
      end

      conn
      |> visit("/discover?scope=groups")
      |> assert_has("h1", text: "Browse groups")
      |> assert_has("h2", text: "Elixir Club")
      |> assert_has(".grid .card .card-meta", text: "3 members")
    end

    test "renders the shared cover fallback for groups without an image", %{
      conn: conn,
      host: host
    } do
      group =
        generate(group(is_public: true, owner_id: host.id, actor: host, name: "Fallback Club"))

      conn
      |> visit("/discover?scope=groups")
      |> assert_has("#discover-group-cover-#{group.id}[data-testid='group-cover']")
      |> assert_has("#discover-group-cover-#{group.id} .group-cover-signal",
        text: "FC",
        exact: true
      )
    end

    test "hides huddlz when scope=groups", %{conn: conn, host: host} do
      public_group = generate(group(is_public: true, owner_id: host.id, actor: host))

      generate(
        huddl(
          group_id: public_group.id,
          creator_id: host.id,
          is_private: false,
          title: "Active Huddl",
          actor: host
        )
      )

      conn
      |> visit("/discover?scope=groups")
      |> refute_has("h3", text: "Active Huddl")
    end

    test "group cards link to group detail page", %{conn: conn, host: host} do
      group =
        generate(
          group(is_public: true, owner_id: host.id, actor: host, name: "Linked Group Test")
        )

      {:ok, _view, html} = live(conn, ~p"/discover?scope=groups")

      assert html
             |> Floki.parse_document!()
             |> Floki.find("a")
             |> Enum.any?(fn link ->
               Floki.attribute(link, "href") == ["/groups/#{group.slug}"] &&
                 link |> Floki.text() |> String.contains?("Linked Group Test")
             end)
    end

    test "default scope=huddlz does not show groups", %{conn: conn, host: host} do
      generate(group(is_public: true, owner_id: host.id, actor: host, name: "Hidden Club"))

      conn
      |> visit("/discover")
      |> refute_has("h2", text: "Hidden Club")
    end

    test "scope chips render with Huddlz active by default", %{conn: conn} do
      conn
      |> visit("/discover")
      |> assert_has(".scope-tab.is-active[aria-current='page']", text: "Huddlz")
      |> refute_has(".scope-tab:not(.is-active)[aria-current]")
    end

    test "scope=groups exposes Groups as the current view", %{conn: conn} do
      conn
      |> visit("/discover?scope=groups")
      |> assert_has(".scope-tab.is-active[aria-current='page']", text: "Groups")
      |> refute_has(".scope-tab:not(.is-active)[aria-current]")
    end

    test "scope=groups empty state when no public groups", %{conn: conn} do
      conn
      |> visit("/discover?scope=groups&q=zzznomatch")
      |> assert_has("p", text: "No groups match this search")
    end
  end

  describe "Scoped views (?yours=...)" do
    setup do
      host = generate(user(role: :user))
      attendee = generate(user(role: :user))
      stranger = generate(user(role: :user))

      host_group = generate(group(is_public: true, owner_id: host.id, actor: host))
      stranger_group = generate(group(is_public: true, owner_id: stranger.id, actor: stranger))

      hosted =
        generate(
          huddl(
            group_id: host_group.id,
            creator_id: host.id,
            is_private: false,
            title: "Hosted by host",
            actor: host
          )
        )

      foreign =
        generate(
          huddl(
            group_id: stranger_group.id,
            creator_id: stranger.id,
            is_private: false,
            title: "Hosted by stranger",
            actor: stranger
          )
        )

      foreign
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      %{host: host, attendee: attendee, hosted: hosted, foreign: foreign}
    end

    test "a readable cancellation stays in Hosting and Attending", ctx do
      Huddlz.Communities.rsvp_huddl!(ctx.hosted, actor: ctx.attendee)
      Huddlz.Communities.cancel_huddl!(ctx.hosted, nil, actor: ctx.host)

      for {viewer, scope} <- [{ctx.host, "hosting"}, {ctx.attendee, "attending"}] do
        ctx.conn
        |> login(viewer)
        |> visit("/discover?yours=#{scope}")
        |> assert_has("a", text: ctx.hosted.title)
      end
    end

    test "?yours=hosting shows only hosted huddlz", %{conn: conn, host: host, hosted: hosted} do
      conn
      |> login(host)
      |> visit("/discover?yours=hosting")
      |> assert_has("h1", text: "huddlz you're hosting")
      |> assert_has("h3", text: hosted.title)
      |> assert_has("a", text: "All huddlz")
    end

    test "?yours=attending shows only attending", %{
      conn: conn,
      attendee: attendee,
      foreign: foreign
    } do
      conn
      |> login(attendee)
      |> visit("/discover?yours=attending")
      |> assert_has("h1", text: "huddlz you're attending")
      |> assert_has("h3", text: foreign.title)
    end

    test "← All huddlz back link preserves active filters", %{conn: conn, host: host} do
      conn
      |> login(host)
      |> visit("/discover?yours=hosting&q=elixir&date_filter=this_week")
      |> assert_has(~s|a[href="/discover?q=elixir&date_filter=this_week"]|,
        text: "All huddlz"
      )
    end

    test "anonymous users redirected from ?yours= scopes to sign-in", %{conn: conn} do
      session = conn |> visit("/discover?yours=hosting")
      assert_path(session, ~p"/sign-in")

      assert Phoenix.Flash.get(session.conn.assigns.flash, :error) =~
               "Sign in to view huddlz you're hosting"

      session = conn |> visit("/discover?yours=attending")
      assert_path(session, ~p"/sign-in")
    end

    test "scoped view with non-matching search shows search-aware empty copy", %{
      conn: conn,
      host: host
    } do
      conn
      |> login(host)
      |> visit("/discover?yours=hosting&q=zzznomatch")
      |> assert_has("p", text: "You aren't hosting any huddlz that match.")
    end
  end

  describe "Cleared location pre-fill" do
    test "anonymous visit to /discover does not produce ?cleared=1 in resulting URL", %{
      conn: conn
    } do
      session = conn |> visit("/discover")
      assert_path(session, ~p"/discover")
    end

    test "clearing location while pre-fill is active drops distance and lat/lng from URL", %{
      conn: conn
    } do
      user = generate(user(role: :user))

      user
      |> Ash.Changeset.for_update(
        :update_home_location,
        %{
          home_location: "Austin, TX",
          home_latitude: 30.2672,
          home_longitude: -97.7431,
          home_time_zone: "America/Chicago"
        },
        actor: user
      )
      |> Ash.update!()

      conn = login(conn, user)
      {:ok, view, _html} = Phoenix.LiveViewTest.live(conn, "/discover")

      view
      |> element(~s|button[aria-label="Clear location"]|)
      |> render_click()

      # Clearing the component notifies its parent asynchronously. Synchronize
      # with the LiveView before checking the navigation message on busy runners.
      render(view)
      assert_patch(view, "/discover?cleared=1")
    end
  end

  describe "while the page is open" do
    test "a full page keeps every card when a new huddl sorts before them", %{conn: conn} do
      host = generate(user())
      group = generate(group(is_public: true, owner_id: host.id, actor: host))
      publish = &generate(huddl(group_id: group.id, actor: host, title: &1, date: &2))
      today = eastern_today()
      for n <- 1..20, do: publish.("Walk no. #{n}", Date.add(today, 5 + n))

      {:ok, view, _html} = live(conn, ~p"/discover")
      shown = view |> render() |> card_titles()
      assert length(shown) == 20

      new = publish.("Early walk", Date.add(today, 1))
      send(view.pid, {:huddl_changed, new.id})

      assert has_element?(view, "button", "Show 1 new huddl")
      assert view |> render() |> card_titles() == shown
    end

    test "the next huddl takes the place of one that leaves a full page", %{conn: conn} do
      host = generate(user())
      group = generate(group(is_public: true, owner_id: host.id, actor: host))
      today = eastern_today()

      [first, second | _] =
        for n <- 1..21,
            do:
              generate(
                huddl(
                  group_id: group.id,
                  actor: host,
                  title: "Walk no. #{n}",
                  date: Date.add(today, n)
                )
              )

      {:ok, view, _html} = live(conn, ~p"/discover")
      refute has_element?(view, ".card-title", "Walk no. 21")

      Huddlz.Communities.cancel_huddl!(first, "It rains", actor: host)

      titles = view |> render() |> card_titles()
      assert length(titles) == 20
      assert [hd(titles), List.last(titles)] == [to_string(second.title), "Walk no. 21"]
    end

    test "the last page still leads back once its huddl would fit on the first", %{conn: conn} do
      host = generate(user())
      group = generate(group(is_public: true, owner_id: host.id, actor: host))

      walks =
        for n <- 1..21,
            do:
              generate(
                huddl(
                  group_id: group.id,
                  actor: host,
                  title: "Walk no. #{n}",
                  date: Date.add(eastern_today(), n)
                )
              )

      {:ok, view, _html} = live(conn, ~p"/discover?page=2")
      Huddlz.Communities.cancel_huddl!(hd(walks), "It rains", actor: host)
      Huddlz.Communities.update_huddl!(List.last(walks), %{title: "Last walk"}, actor: host)
      assert view |> render() |> card_titles() == ["Last walk"]

      view |> element("#discovery-pagination-previous") |> render_click()
      assert view |> render() |> card_titles() |> length() == 20
    end
  end

  describe "live navigation" do
    setup do
      host = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: host.id, actor: host))

      huddl =
        generate(
          huddl(
            group_id: group.id,
            creator_id: host.id,
            is_private: false,
            title: "Async Arrival",
            actor: host
          )
        )

      %{huddl: huddl, group: group}
    end

    test "renders a skeleton grid until the search completes", %{conn: conn, huddl: huddl} do
      {:ok, view, html} = live_navigate(conn, ~p"/discover")
      document = Floki.parse_document!(html)

      assert Floki.find(document, ".grid-skeleton[aria-busy='true'] .card.is-skeleton") != []
      assert Floki.find(document, "h3.card-title") == []

      html = render_async(view, 5_000)

      assert html =~ huddl.title
      refute html =~ "grid-skeleton"
    end

    test "a filter patch after arrival keeps results in the response", %{
      conn: conn,
      huddl: huddl
    } do
      {:ok, view, _html} = live_navigate(conn, ~p"/discover")
      render_async(view, 5_000)

      html = view |> element(".chip-group a.chip", "Newest") |> render_click()

      assert html =~ huddl.title
      refute html =~ "grid-skeleton"
    end

    test "a search still running when the tab changes does not replace what is shown", %{
      conn: conn,
      huddl: huddl,
      group: group
    } do
      hold_background_queries()
      {:ok, view, _html} = live_navigate(conn, ~p"/discover")
      assert_receive {:held, search}, 5_000

      html = view |> element("a.scope-tab", "Groups") |> render_click()
      assert has_element?(view, ".card-title", to_string(group.name))
      refute html =~ "grid-skeleton"

      send(search, :continue)
      render_async(view, 5_000)

      assert has_element?(view, ".card-title", to_string(group.name))
      refute has_element?(view, ".card-title", huddl.title)
    end

    test "a search that crashes on arrival leaves a page that fills with the next news", %{
      conn: conn,
      huddl: huddl
    } do
      hold_background_queries()
      {:ok, view, _html} = live_navigate(conn, ~p"/discover")
      assert_receive {:held, search}, 5_000

      Mimic.stub(DataLayer, :run_query, fn query, resource ->
        if self() == search, do: raise("the search crashed")
        Mimic.call_original(DataLayer, :run_query, [query, resource])
      end)

      send(search, :continue)

      render_async(view, 5_000)
      send(view.pid, {:huddl_changed, huddl.id})
      assert has_element?(view, ".card-title", huddl.title)
    end

    test "a full page load keeps the results in the first render", %{conn: conn, huddl: huddl} do
      {:ok, _view, html} = live(conn, ~p"/discover")

      assert html =~ huddl.title
      refute html =~ "grid-skeleton"
    end
  end

  defp card_titles(html) do
    html |> Floki.parse_document!() |> Floki.find("h3.card-title") |> Enum.map(&Floki.text/1)
  end

  # Holds the search a page runs in the background at its first query, until
  # the test tells it to continue or ends.
  defp hold_background_queries do
    test = self()
    handler = "hold-search-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:huddlz, :repo, :query],
      fn _event, _measurements, _metadata, _config ->
        background? =
          test in Process.get(:"$callers", []) and
            match?({Phoenix.LiveView.Async, _, _}, Process.get(:"$initial_call"))

        if background? and not Process.get(:held_once, false) do
          Process.put(:held_once, true)
          test_ended = Process.monitor(test)
          send(test, {:held, self()})

          receive do
            :continue -> Process.demonitor(test_ended, [:flush])
            {:DOWN, ^test_ended, :process, _pid, _reason} -> :ok
          end
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  defp live_navigate(conn, path) do
    conn
    |> put_connect_params(%{"_live_referer" => "http://localhost/agenda"})
    |> live(path)
  end
end
