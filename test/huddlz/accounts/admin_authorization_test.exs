defmodule Huddlz.Accounts.AdminAuthorizationTest do
  @moduledoc """
  Tests for the admin authorization functionality in the User resource.
  Following the Ash.Test patterns from https://hexdocs.pm/ash/test-resources.html
  """

  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  setup do
    admin_user = generate(user(role: :admin))
    regular_user = generate(user(role: :user))
    verified_user = generate(user(role: :user))

    {:ok, %{admin: admin_user, regular: regular_user, verified: verified_user}}
  end

  describe "admin permissions" do
    test "admin authorization checks", %{admin: admin, regular: regular, verified: verified} do
      # Test using Ash's built-in authorization
      assert admin.role == :admin
      assert regular.role == :user
      assert verified.role == :user
    end

    test "admin users can search for users", %{admin: admin, regular: regular, verified: verified} do
      # Test search_users with different actors
      assert {:ok, [found]} = Accounts.search_users(to_string(regular.email), actor: admin)
      assert found.id == regular.id

      # Regular and users receive empty results for security
      assert {:ok, []} = Accounts.search_users(to_string(regular.email), actor: regular)
      assert {:ok, []} = Accounts.search_users(to_string(regular.email), actor: verified)

      # Bang version with empty results doesn't raise an error
      assert [] = Accounts.search_users!(to_string(regular.email), actor: regular)
    end

    test "role authorization check functions work", %{
      admin: admin,
      regular: regular,
      verified: verified
    } do
      # Use Ash's can? to test permissions
      assert Ash.can?({User, :update_role}, admin)
      refute Ash.can?({User, :update_role}, regular)
      refute Ash.can?({User, :update_role}, verified)

      # Test that users cannot update roles
      assert_raise Ash.Error.Forbidden, fn ->
        Accounts.update_role!(verified, :admin, actor: regular)
      end
    end

    test "admins cannot change their own role (footgun guard)", %{admin: admin} do
      # Regression: an admin demoting themselves locks them out of `/admin`
      # with no recovery path through the UI. Block it at the action level.
      assert {:error, %Ash.Error.Invalid{}} =
               Accounts.update_role(admin, :user, actor: admin)
    end

    test "admins can still change other admins' roles", %{admin: admin} do
      # Sanity: the self-role guard is scoped to self, not "any admin".
      other_admin = generate(user(role: :admin))

      assert {:ok, demoted} = Accounts.update_role(other_admin, :user, actor: admin)
      assert demoted.role == :user
    end

    test "Ash.can? rejects self-role-change at the record level", %{admin: admin} do
      # Drives the AdminLive UI gate: the self-edit form is hidden via
      # `Ash.can?({user, :update_role}, current_user)`. If this slips back to
      # true, admins would render an Update button on their own row that the
      # action's validate would then reject — confusing footgun.
      refute Ash.can?({admin, :update_role}, admin)
    end

    test "Ash.can? allows record-level update on other admins", %{admin: admin} do
      # Counterpart to the self-block: the scoped admin bypass must still
      # authorize when the target isn't the actor.
      other = generate(user(role: :admin))

      assert Ash.can?({other, :update_role}, admin)
    end
  end
end
