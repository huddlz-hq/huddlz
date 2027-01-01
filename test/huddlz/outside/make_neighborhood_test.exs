defmodule Huddlz.Outside.MakeNeighborhoodTest do
  @moduledoc "What becomes of a spot where a huddl is coming up and no neighborhood is."
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  alias Huddlz.Outside
  alias Huddlz.Outside.FindNeighborhoods
  alias Huddlz.Outside.MakeNeighborhood
  alias Huddlz.Outside.OpenStreetMap
  alias Huddlz.Test.PaperTown

  @marfa %{"latitude" => 30.31, "longitude" => -104.02, "time_zone" => "America/Chicago"}

  setup do
    owner = generate(user())
    %{owner: owner, group: generate(group(is_public: true, actor: owner))}
  end

  defp upcoming(%{owner: owner, group: group}, opts) do
    [group_id: group.id, creator_id: owner.id, latitude: 30.3095, longitude: -104.0206]
    |> Keyword.merge(opts)
    |> huddl_at_location()
    |> generate()
  end

  defp names(area \\ nil) do
    for neighborhood <- Outside.list_neighborhoods!(authorize?: false, load: [:area]),
        area == nil or neighborhood.area.name == area,
        do: neighborhood.name
  end

  test "only public huddlz to go to that no neighborhood holds need one", context do
    upcoming(context, latitude: 29.91994, longitude: -81.32391)
    upcoming(context, is_private: true)
    upcoming(context, event_type: :virtual)
    upcoming(context, starts_at: ~U[2026-01-05 18:00:00Z], ends_at: ~U[2026-01-05 20:00:00Z])
    assert :ok = perform_job(FindNeighborhoods, %{})
    refute_enqueued(worker: MakeNeighborhood)

    for _week <- 1..2, do: upcoming(context, title: "Stargazing")
    for _run <- 1..2, do: assert(:ok = perform_job(FindNeighborhoods, %{}))
    assert [%{args: %{"longitude" => -104.021}}] = all_enqueued(worker: MakeNeighborhood)
  end

  test "a new area comes with its first neighborhood" do
    PaperTown.stub("Marfa")
    assert {:ok, %{id: id}} = perform_job(MakeNeighborhood, @marfa)

    assert ["Marfa"] = names("Marfa")
    map = Outside.get_neighborhood_map!(id).map |> :zlib.gunzip() |> Jason.decode!()
    assert %{"reach" => 1800, "buildings" => [_ | _], "water" => [_lake]} = map
    assert length(map["streets"]) == 8
  end

  test "the next one in the same area has a name of its own" do
    PaperTown.stub("Marfa")
    {:ok, %{area_id: area_id}} = perform_job(MakeNeighborhood, @marfa)

    # The map calls everything here Marfa, so it goes by a street.
    assert {:ok, %{area_id: ^area_id, name: name}} =
             perform_job(MakeNeighborhood, %{@marfa | "latitude" => 30.36})

    assert name =~ "Street"
  end

  test "a spot that got its neighborhood in the meantime is done" do
    PaperTown.stub("Marfa")
    {:ok, _} = perform_job(MakeNeighborhood, @marfa)
    Req.Test.stub(OpenStreetMap, fn _conn -> flunk("asked for the map again") end)
    assert :ok = perform_job(MakeNeighborhood, %{@marfa | "latitude" => 30.312})
  end

  test "a place where nothing has a name still gets one" do
    Req.Test.stub(OpenStreetMap, fn conn ->
      town = PaperTown.town({30.31, -104.02}, "Marfa")

      PaperTown.answer(
        conn,
        for(piece <- town, do: update_in(piece["tags"], &Map.delete(&1, "name")))
      )
    end)

    assert {:ok, %{name: "New neighborhood"}} = perform_job(MakeNeighborhood, @marfa)
  end

  test "nothing is made where there are no streets" do
    Req.Test.stub(OpenStreetMap, &PaperTown.answer(&1, []))
    before = names()
    assert {:cancel, _reason} = perform_job(MakeNeighborhood, @marfa)
    assert names() == before
  end

  test "it tries again when the map server is busy or stops halfway" do
    for answer <- [
          &Plug.Conn.send_resp(&1, 429, "busy"),
          &Plug.Conn.send_resp(&1, 200, ~s({\n  "elements": [\n\n{\n  "type": "way"\n},\n)),
          &Req.Test.transport_error(&1, :timeout)
        ] do
      Req.Test.stub(OpenStreetMap, answer)
      assert {:error, _reason} = perform_job(MakeNeighborhood, @marfa)
    end
  end
end
