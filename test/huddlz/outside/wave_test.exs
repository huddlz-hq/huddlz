defmodule Huddlz.Outside.WaveTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Outside

  setup do
    owner = generate(user())
    group = generate(group(is_public: true, actor: owner))
    huddl = generate(huddl_at_location(group_id: group.id, creator_id: owner.id))
    %{person: generate(user()), owner: owner, group: group, huddl: huddl}
  end

  test "a wave shows its character, and nobody learns whose it is", context do
    %{person: person, huddl: huddl} = context
    Outside.dress!(%{top: :pink, cut: :bun}, actor: person)
    Outside.leave_wave!(huddl.id, :party, actor: person)

    for actor <- [nil, generate(user())] do
      assert [wave] = Outside.list_waves!([huddl.id], actor: actor)
      assert %{hello: :party, look: %{top: :pink, cut: :bun}} = wave
      assert %Ash.NotLoaded{} = wave.user_id
    end

    assert [] = Outside.list_my_waves!([huddl.id], actor: generate(user()))
    assert [%{hello: :party}] = Outside.list_my_waves!([huddl.id], actor: person)
  end

  test "a second wave at the same huddl takes the place of the first", context do
    %{person: person, huddl: huddl} = context
    Outside.leave_wave!(huddl.id, :hi, actor: person)
    Outside.leave_wave!(huddl.id, :love, actor: person)
    assert [%{hello: :love}] = Outside.list_waves!([huddl.id])
  end

  test "only whoever left it takes it back", %{person: person, huddl: huddl} do
    wave = Outside.leave_wave!(huddl.id, :hi, actor: person)

    for actor <- [nil, generate(user()), generate(user(role: :admin))],
        do: assert({:error, %Ash.Error.Forbidden{}} = Outside.take_back_wave(wave, actor: actor))

    viewed = Ash.Resource.put_metadata(person, :impersonation, %Huddlz.Admin.Impersonation{})
    assert {:error, %Ash.Error.Forbidden{}} = Outside.take_back_wave(wave, actor: viewed)
    assert {:error, %Ash.Error.Forbidden{}} = Outside.leave_wave(huddl.id, :love, actor: viewed)

    assert :ok = Outside.take_back_wave(wave, actor: person)
    assert [] = Outside.list_waves!([huddl.id])
  end

  test "waves are left only where anyone can go, by someone with a confirmed account", context do
    %{person: person, owner: owner, group: group, huddl: huddl} = context

    private =
      generate(huddl_at_location(group_id: group.id, creator_id: owner.id, is_private: true))

    assert {:error, _} = Outside.leave_wave(private.id, :hi, actor: owner)
    assert {:error, _} = Outside.leave_wave(Ash.UUID.generate(), :hi, actor: person)
    assert {:error, _} = Outside.leave_wave(huddl.id, :hi)

    assert {:error, _} =
             Outside.leave_wave(huddl.id, :hi, actor: generate(user(confirmed_at: nil)))

    assert {:error, _} = Outside.leave_wave(huddl.id, :rude, actor: person)
  end

  test "a huddl that is no longer public keeps its waves to itself", context do
    %{person: person, huddl: huddl} = context
    Outside.leave_wave!(huddl.id, :hi, actor: person)
    Ash.Seed.update!(huddl, %{is_private: true})
    assert [] = Outside.list_waves!([huddl.id], actor: person)
  end

  test "deleting the account takes the character, the waves and the visits with it", context do
    person =
      generate(user_with_password()) |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

    Outside.dress!(%{top: :red}, actor: person)
    Outside.leave_wave!(context.huddl.id, :hi, actor: person)
    Outside.mark_visit!(:outside, person.id, actor: person)

    Accounts.delete_account!(person, "Password123!", actor: person)

    for resource <- [Outside.Character, Outside.Wave, Outside.Visit],
        do: assert([] = Ash.read!(resource, authorize?: false))
  end
end
