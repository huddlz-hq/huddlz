defmodule Huddlz.NameRulesTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Communities

  @link_in_name "Leave links and web addresses out of the name."
  @link_in_title "Leave links and web addresses out of the title."
  @like_staff "Choose a name that doesn't look like it comes from huddlz or its staff."

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, name: "Harbor Makers"))
    %{owner: owner, group: group}
  end

  describe "links" do
    test "stay out of group names", %{owner: owner, group: group} do
      for name <- [
            "Prize https://bit.ly/example",
            "www.example.test",
            "Win at example.com",
            "Free tickets (example.com/path)",
            "例子.com",
            "my-asp.net",
            "asp.net.example.com",
            "asp.net/",
            "asp.net/path",
            "socket.io/#docs",
            "asp.net?next=example",
            "asp.net#example",
            "Write to win@example.com"
          ] do
        assert {:error, error} = rename(group, name, owner)
        assert @link_in_name in messages(error, :name), name
      end
    end

    test "stay out of people's names, whatever they lead to", %{owner: owner} do
      for name <- ["socket.io", "Fast.ai", "ASP.NET"] do
        assert {:error, error} = Accounts.update_display_name(owner, name, actor: owner)

        assert messages(error, :display_name) ==
                 ["Choose a display name without links or email addresses."]
      end
    end

    test "leave ordinary group names alone", %{owner: owner, group: group} do
      for name <- [
            "Bay Area ASP.NET",
            "ASP.NET: Beginners",
            "Why ASP.NET?",
            "Austin .NET Users",
            "Node.js & Socket.IO",
            "Fast.ai Study Group",
            "St. Mary's Choir",
            "J.R.R. Tolkien Readers",
            "Lunch@Noon",
            "Version 2.0"
          ] do
        assert {:ok, renamed} = rename(group, name, owner)
        assert to_string(renamed.name) == name
      end
    end

    test "stay out of huddl titles", %{owner: owner, group: group} do
      huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      assert {:error, error} =
               Communities.update_huddl(huddl, %{title: "Claim it at example.com"}, actor: owner)

      assert @link_in_title in messages(error, :title)

      assert {:ok, _huddl} =
               Communities.update_huddl(huddl, %{title: "Billing Support 101 @ huddlz HQ"},
                 actor: owner
               )
    end

    test "a name far too long is only told so", %{owner: owner, group: group} do
      # The last one is a single letter with a great many accents on it.
      for pasted <- [
            String.duplicate("a", 200_000),
            String.duplicate("a.", 100_000),
            "a" <> String.duplicate("\u0301", 200_000)
          ] do
        {microseconds, result} = :timer.tc(fn -> rename(group, pasted, owner) end)

        assert {:error, error} = result
        assert messages(error, :name) == ["Must be between 3 and 100 characters"]
        assert microseconds < 1_000_000
      end
    end

    test "in a name given before the rule don't get in the way of other changes",
         %{owner: owner, group: group} do
      group = Ash.Seed.update!(group, %{name: "example.com"})

      assert {:ok, updated} = edit(group, %{description: "New words"}, owner)

      assert to_string(updated.name) == "example.com"
    end
  end

  describe "names that look like huddlz staff" do
    @staff_names [
      "huddlz Support",
      "Support | HUDDLZ",
      "huddlzsupport",
      "The Official huddlz",
      "h u d d l z",
      "h.u.d.d.l.z help",
      "hudd1z",
      "huddIz billing",
      "hudd|z",
      "ｈｕｄｄｌｚ",
      "𝐡𝐮𝐝𝐝𝐥𝐳 care",
      "Support",
      "Support Team",
      "Customer Service",
      "Help Desk",
      "Site Admin",
      "ADMINISTRATOR",
      "Moderator 2",
      "Support２",
      "Trust & Safety",
      "Billing Department",
      "Your Account",
      "⚠️ Security Alert ⚠️",
      "Huddle Support",
      "Support | Team"
    ]

    @ordinary_names [
      "Grief Support Circle",
      "Alex Admin",
      "Security Meetup",
      "Team Trivia",
      "The Team",
      "Huddle Up Dads",
      "The Huddl Zone",
      "Self Help Readers",
      "Safety First Climbers",
      "Officially Tired Parents"
    ]

    test "are refused for people" do
      person = generate(user(display_name: "Alex"))

      for name <- @staff_names do
        assert {:error, error} = Accounts.update_display_name(person, name, actor: person)
        assert @like_staff in messages(error, :display_name), name
      end

      for name <- @ordinary_names do
        assert {:ok, %{display_name: ^name}} =
                 Accounts.update_display_name(person, name, actor: person)
      end
    end

    test "are refused for groups", %{owner: owner, group: group} do
      for name <- @staff_names do
        assert {:error, error} = rename(group, name, owner)
        assert @like_staff in messages(error, :name), name
      end

      for name <- @ordinary_names do
        assert {:ok, renamed} = rename(group, name, owner)
        assert to_string(renamed.name) == name
      end
    end

    test "given before the rule can be saved again unchanged" do
      person = Ash.Seed.update!(generate(user()), %{display_name: "Support"})

      assert {:ok, %{display_name: "Support"}} =
               Accounts.update_display_name(person, "Support", actor: person)

      assert {:error, error} = Accounts.update_display_name(person, "Help Desk", actor: person)
      assert @like_staff in messages(error, :display_name)
    end

    test "are refused when signing up" do
      assert {:error, error} =
               Huddlz.Accounts.User
               |> Ash.Changeset.for_create(:register_with_password, %{
                 email: "new-person@example.com",
                 display_name: "huddlz Support",
                 password: "Password123!",
                 password_confirmation: "Password123!",
                 legal_acceptance: true
               })
               |> Ash.create()

      assert @like_staff in messages(error, :display_name)
    end
  end

  defp rename(group, name, owner), do: edit(group, %{name: name}, owner)

  defp edit(group, changes, owner) do
    group
    |> Ash.Changeset.for_update(:update_details, changes, actor: owner)
    |> Ash.update()
  end

  defp messages(error, field) do
    for %{field: ^field, message: message} <- error.errors, do: message
  end
end
