defmodule HuddlzWeb.ViewingSettingsTest do
  use HuddlzWeb.ConnCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Accounts.ApiKey
  alias Phoenix.LiveViewTest

  test "confirmation cannot replace a viewing with the viewed account's own sign-in", %{
    conn: conn
  } do
    admin = generate(user(role: :admin))
    person = generate(user(confirmed_at: nil))
    {:ok, token} = Accounts.Confirmation.mint(person)
    viewing = conn |> login(admin) |> post(~p"/admin/impersonations/#{person.id}")

    viewing
    |> recycle()
    |> visit("/confirm_new_user/#{token}")
    |> assert_has("h2", text: "Only the account holder can confirm their email.")

    refused =
      viewing |> recycle() |> post(~p"/auth/user/confirm_new_user", user: %{confirm: token})

    assert get_session(refused, :user_token) == get_session(viewing, :user_token)
    refute Accounts.get_user!(person.id, authorize?: false).confirmed_at
  end

  test "profile and key settings stay read-only during a viewing", %{conn: conn} do
    admin = generate(user(role: :admin))
    person = generate(user())

    key =
      Ash.create!(
        ApiKey,
        %{name: "Existing key", expires_at: DateTime.add(DateTime.utc_now(), 7, :day)},
        actor: person
      )

    session =
      conn |> login(admin) |> visit("/admin/users") |> click_link("View as #{person.email}")

    profile = visit(session, "/profile")

    for {action, params} <- [
          {"update_password", %{"form" => %{}}},
          {"change_email", %{"email_change" => %{}}},
          {"resend_email_change", %{}},
          {"cancel_email_change", %{}}
        ] do
      assert LiveViewTest.render_hook(profile.view, action, params) =~ "Only the account holder"
    end

    reloaded = Accounts.get_user!(person.id, authorize?: false)
    assert reloaded.hashed_password == person.hashed_password
    assert reloaded.pending_email_change == person.pending_email_change

    keys = profile |> visit("/profile/api-keys") |> refute_has("button", text: "Revoke")

    for action <- ~w(ask_revoke revoke remove),
        do: LiveViewTest.render_hook(keys.view, action, %{id: key.id})

    assert Ash.get!(ApiKey, key.id, actor: person).name == "Existing key"
  end
end
