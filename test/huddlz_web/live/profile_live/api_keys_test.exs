defmodule HuddlzWeb.ProfileLive.ApiKeysTest do
  use HuddlzWeb.ConnCase, async: true

  alias Huddlz.Accounts.ApiKey
  alias Huddlz.Test.Helpers.Authentication

  test "a key made before creation dates were recorded shows no created date", %{conn: conn} do
    user = generate(user())

    key =
      ApiKey
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Old script", expires_at: DateTime.add(DateTime.utc_now(), 30 * 86_400)},
        actor: user
      )
      |> Ash.create!()

    Ash.Seed.update!(key, %{inserted_at: nil})

    conn
    |> Authentication.login(user)
    |> visit("/profile/api-keys")
    |> assert_has("#api-key-#{key.id}", text: "Old script")
    |> assert_has("#api-key-#{key.id}", text: "Expires")
    |> refute_has("#api-key-#{key.id}", text: "Created")
  end

  test "an administrator viewing as someone can't create a key for them", %{conn: conn} do
    admin = generate(user(role: :admin))
    member = generate(user())

    session =
      conn
      |> Authentication.login(admin)
      |> visit("/admin/users")
      |> click_link("View as #{member.email}")
      |> visit("/profile/api-keys")
      |> assert_has("*", text: "Keys can't be created while viewing as someone else")
      |> refute_has("button", text: "Create key")

    # Asking anyway opens no form, and sending the form anyway creates nothing.
    refute Phoenix.LiveViewTest.render_click(session.view, "new_key") =~ "api-key-form"
    send_form_events(session.view)
    assert Ash.read!(ApiKey, authorize?: false) == []
  end

  test "form events with no form open are ignored", %{conn: conn} do
    session = conn |> Authentication.login(generate(user())) |> visit("/profile/api-keys")

    send_form_events(session.view)
    assert Ash.read!(ApiKey, authorize?: false) == []

    # Nor does a second submit make a second key once the first is shown.
    session =
      session
      |> click_button("Create key")
      |> fill_in("Name", with: "Laptop")
      |> click_button("#api-key-form button[type=submit]", "Create key")
      |> assert_has("#new-api-key")

    send_form_events(session.view)
    assert [%{name: "Laptop"}] = Ash.read!(ApiKey, authorize?: false)
  end

  defp send_form_events(view) do
    for event <- ["validate", "create"] do
      html =
        Phoenix.LiveViewTest.render_hook(view, event, %{
          "api_key" => %{"name" => "Planted", "expires_in_days" => "30"}
        })

      assert html =~ "API keys"
    end
  end
end
