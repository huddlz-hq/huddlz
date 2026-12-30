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

  test "only the account holder can set a first password", ctx do
    credentials = %{password: "First password 123!", password_confirmation: "First password 123!"}
    assert is_nil(ctx.user.hashed_password)

    assert {:error, %Ash.Error.Forbidden{}} =
             Ash.update(ctx.user, credentials, action: :set_password, actor: ctx.viewer)

    assert is_nil(Accounts.get_user!(ctx.user.id, authorize?: false).hashed_password)

    assert {:ok, _user} =
             Ash.update(ctx.user, credentials, action: :set_password, actor: ctx.user)
  end

  test "viewing cannot authorize sign-in, recovery, or account removal", ctx do
    for action <- [
          :set_password,
          :change_password,
          :change_email,
          :resend_email_change,
          :cancel_email_change,
          :approve_email_change,
          :report_email_change,
          :confirm,
          :resend_confirmation,
          :delete_account,
          :reset_password_with_token,
          :agree_to_rules_check,
          :withdraw_rules_check_agreement
        ] do
      refute Ash.can?({ctx.user, action}, ctx.viewer), "viewing permits #{action}"
    end

    for action <- [
          :log_out_everywhere,
          :register_with_password,
          :request_password_reset_token,
          :sign_in_with_password,
          :sign_in_with_token,
          :sign_in_with_api_key
        ] do
      refute Ash.can?({Huddlz.Accounts.User, action}, ctx.viewer), "viewing permits #{action}"
    end
  end
end
