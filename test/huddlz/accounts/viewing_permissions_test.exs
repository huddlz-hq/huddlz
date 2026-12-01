defmodule Huddlz.Accounts.ViewingPermissionsTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Accounts
  alias Huddlz.Accounts.{AccountReport, UserBlock}

  setup do
    user = generate(user())
    admin = generate(user(role: :admin))
    viewing = Huddlz.Admin.start_impersonation!(user.id, actor: admin)
    %{user: user, viewer: Ash.Resource.put_metadata(user, :impersonation, viewing)}
  end

  test "reporting and changing blocks require the person's own session", ctx do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: true))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    block = Accounts.block_group_owner!(group.id, actor: ctx.user)

    for action <- [
          {AccountReport, :report, %{reported_user_id: owner.id, reason: :spam}},
          {AccountReport, :report_group, %{group_id: group.id, reason: :spam}},
          {AccountReport, :report_organizer, %{huddl_id: huddl.id, reason: :spam}},
          {UserBlock, :block_group_owner, %{group_id: group.id}},
          {UserBlock, :block_organizer, %{huddl_id: huddl.id}},
          {block, :unblock, %{}}
        ] do
      assert Ash.can?(action, ctx.user)
      refute Ash.can?(action, ctx.viewer), "viewing permits #{elem(action, 1)}"
    end
  end
end
