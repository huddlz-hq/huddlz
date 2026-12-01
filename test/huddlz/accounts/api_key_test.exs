defmodule Huddlz.Accounts.ApiKeyTest do
  use Huddlz.DataCase, async: true

  require Ash.Query

  alias Huddlz.Accounts.{ApiKey, User}

  describe "ApiKey :create action" do
    test "requires an absolute expiry in the future and within 365 days" do
      user = generate(user())

      for expires_at <- [DateTime.utc_now(), DateTime.add(in_days(365), 1, :hour)] do
        assert {:error, %Ash.Error.Invalid{errors: errors}} =
                 Ash.create(ApiKey, %{name: "Laptop", expires_at: expires_at}, actor: user)

        assert Enum.any?(errors, &match?(%{field: :expires_at}, &1))
      end

      for expires_at <- [DateTime.add(DateTime.utc_now(), 60), in_days(365)] do
        assert DateTime.compare(build_key!(user, expires_at).expires_at, expires_at) == :eq
      end
    end

    test "checks the final expiry when the key is issued" do
      changeset =
        ApiKey
        |> Ash.Changeset.for_create(:create, %{name: "Laptop", expires_at: in_days(7)},
          actor: generate(user())
        )
        |> Ash.Changeset.change_attribute(:expires_at, in_days(-1))

      assert {:error, %Ash.Error.Invalid{errors: errors}} = Ash.create(changeset)
      assert Enum.any?(errors, &match?(%{field: :expires_at}, &1))
    end

    test "generates a plaintext key with the huddlz prefix and persists a hash" do
      user = generate(user())

      {:ok, record} =
        ApiKey
        |> Ash.Changeset.for_create(
          :create,
          %{name: "Laptop", expires_at: in_days(7)},
          actor: user
        )
        |> Ash.create()

      plaintext = record.__metadata__.plaintext_api_key

      assert is_binary(plaintext)
      assert String.starts_with?(plaintext, "huddlz_")
      assert is_binary(record.api_key_hash)
      assert record.user_id == user.id
    end
  end

  describe "names" do
    test "a key needs a name" do
      user = generate(user())

      assert {:error, %Ash.Error.Invalid{}} =
               ApiKey
               |> Ash.Changeset.for_create(:create, %{name: "  ", expires_at: in_days(7)},
                 actor: user
               )
               |> Ash.create()
    end
  end

  describe "audit history" do
    test "keeps a key's lifecycle without its name, hash or last use" do
      user = generate(user())
      key = build_key!(user, in_days(7))
      Ash.update!(key, %{}, action: :mark_used, actor: signed_in_with(key))
      :ok = Ash.destroy(key, actor: user)

      versions =
        ApiKey.Version
        |> Ash.Query.filter(version_source_id == ^key.id)
        |> Ash.read!(authorize?: false)

      assert versions |> Enum.map(& &1.version_action_name) |> Enum.sort() == [:create, :destroy]

      for version <- versions do
        refute Map.has_key?(version.changes, "name")
        refute Map.has_key?(version.changes, "api_key_hash")
        refute Map.has_key?(version.changes, "last_used_at")
      end
    end
  end

  describe ":mark_used action" do
    test "stamps the first use and skips repeats within a minute" do
      key = build_key!(generate(user()), in_days(7))
      with_key = signed_in_with(key)
      assert key.last_used_at == nil

      used = Ash.update!(key, %{}, action: :mark_used, actor: with_key)
      assert %DateTime{} = used.last_used_at

      again = Ash.update!(used, %{}, action: :mark_used, actor: with_key)
      assert again.last_used_at == used.last_used_at

      stale = Ash.Seed.update!(again, %{last_used_at: DateTime.add(again.last_used_at, -120)})
      later = Ash.update!(stale, %{}, action: :mark_used, actor: with_key)
      assert DateTime.after?(later.last_used_at, stale.last_used_at)
    end

    test "a key records only its own use" do
      user = generate(user())
      own = build_key!(user, in_days(7))
      sibling = build_key!(user, in_days(7))
      strangers = build_key!(generate(user()), in_days(7))

      for key <- [sibling, strangers] do
        assert {:error, %Ash.Error.Forbidden{}} =
                 Ash.update(key, %{}, action: :mark_used, actor: signed_in_with(own))

        assert Ash.get!(ApiKey, key.id, authorize?: false).last_used_at == nil
      end
    end

    test "a sign-in records no key's use" do
      user = generate(user())
      key = build_key!(user, in_days(7))

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.update(key, %{}, action: :mark_used, actor: user)
    end

    test "an existing key with more than a year left can still be used and revoked" do
      user = generate(user())
      key = user |> build_key!(in_days(7)) |> Ash.Seed.update!(%{expires_at: in_days(400)})

      assert %{valid: true} = load_valid(key)

      assert {:ok, %{last_used_at: %DateTime{}}} =
               Ash.update(key, %{}, action: :mark_used, actor: signed_in_with(key))

      assert :ok = Ash.destroy(key, actor: user)
    end
  end

  describe "managing keys takes a sign-in" do
    test "a key can't create, read or revoke keys, its own included" do
      user = generate(user())
      other = build_key!(user, in_days(7))
      own = build_key!(user, in_days(7))
      with_key = signed_in_with(own)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.create(ApiKey, %{name: "Successor", expires_at: in_days(365)}, actor: with_key)

      assert {:error, %Ash.Error.Forbidden{}} = Ash.read(ApiKey, actor: with_key)

      for key <- [other, own] do
        assert {:error, %Ash.Error.Forbidden{}} = Ash.get(ApiKey, key.id, actor: with_key)
        assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(key, actor: with_key)
      end

      assert length(Ash.read!(ApiKey, actor: user)) == 2
    end

    test "a key still records its own use" do
      own = build_key!(generate(user()), in_days(7))

      assert {:ok, %{last_used_at: %DateTime{}}} =
               Ash.update(own, %{}, action: :mark_used, actor: signed_in_with(own))
    end

    test "an administrator viewing as someone can't create a key for them" do
      admin = generate(user(role: :admin))
      user = generate(user())
      key = build_key!(user, in_days(7))

      impersonation = Huddlz.Admin.start_impersonation!(user.id, actor: admin)
      viewed_as = Ash.Resource.put_metadata(user, :impersonation, impersonation)

      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.create(ApiKey, %{name: "Planted", expires_at: in_days(7)}, actor: viewed_as)

      assert [%{id: id}] = Ash.read!(ApiKey, actor: viewed_as)
      assert id == key.id
      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(key, actor: viewed_as)
    end
  end

  describe "ownership invariants" do
    test "fails to create without an actor" do
      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               ApiKey
               |> Ash.Changeset.for_create(:create, %{name: "Laptop", expires_at: in_days(7)})
               |> Ash.create(authorize?: false)

      assert Enum.any?(errors, fn err ->
               match?(%Ash.Error.Changes.InvalidRelationship{relationship: :user}, err)
             end)
    end

    test "deleting the owning user cascades to their api keys" do
      user = generate(user())
      key = build_key!(user, in_days(7))

      Huddlz.Repo.query!("DELETE FROM users WHERE id = $1", [Ecto.UUID.dump!(user.id)])

      assert {:ok, []} =
               ApiKey
               |> Ash.Query.filter(id == ^key.id)
               |> Ash.read(authorize?: false)
    end
  end

  describe ":valid calculation" do
    test "is true while expires_at is in the future, false once it passes" do
      user = generate(user())

      future = build_key!(user, in_days(7))
      past = expired_api_key(user, "Old laptop")

      assert load_valid(future).valid
      refute load_valid(past).valid
    end
  end

  describe "User.sign_in_with_api_key" do
    test "returns the user when given a valid plaintext key" do
      user = generate(user())
      plaintext = build_key!(user, in_days(7)).__metadata__.plaintext_api_key

      assert {:ok, returned} =
               User
               |> Ash.Query.for_read(:sign_in_with_api_key, %{api_key: plaintext})
               |> Ash.read_one()

      assert returned.id == user.id
    end

    test "fails for a malformed key" do
      result =
        User
        |> Ash.Query.for_read(:sign_in_with_api_key, %{api_key: "huddlz_not-a-real-key"})
        |> Ash.read_one()

      refute match?({:ok, %User{}}, result)
    end

    test "fails when the key is expired" do
      user = generate(user())
      plaintext = expired_api_key(user, "Old laptop").__metadata__.plaintext_api_key

      result =
        User
        |> Ash.Query.for_read(:sign_in_with_api_key, %{api_key: plaintext})
        |> Ash.read_one()

      refute match?({:ok, %User{}}, result)
    end
  end

  defp build_key!(user, expires_at) do
    ApiKey
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Laptop", expires_at: expires_at},
      actor: user
    )
    |> Ash.create!()
  end

  # The person as a request authenticated with this key sees them.
  defp signed_in_with(key) do
    User
    |> Ash.Query.for_read(:sign_in_with_api_key, %{api_key: key.__metadata__.plaintext_api_key})
    |> Ash.read_one!()
  end

  defp load_valid(record) do
    record |> Ash.load!([:valid], authorize?: false)
  end

  defp in_days(days) do
    DateTime.utc_now() |> DateTime.add(days * 24 * 3600, :second)
  end
end
