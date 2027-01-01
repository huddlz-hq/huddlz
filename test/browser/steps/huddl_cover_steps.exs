defmodule BrowserHuddlCoverSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest

  alias Huddlz.Communities

  step "I run a group with an upcoming huddl whose cover cannot be loaded", context do
    owner = generate(user(role: :user))

    group =
      generate(group(name: "Quilt Yard", owner_id: owner.id, is_public: true, actor: owner))

    huddl =
      generate(
        huddl(
          title: "Patchwork evening",
          group_id: group.id,
          actor: owner,
          date: Date.add(eastern_today(), 2)
        )
      )

    path = "/uploads/huddl_cover_images/#{huddl.id}/never-stored.jpg"

    Communities.create_huddl_cover_image!(
      %{
        filename: "never-stored.jpg",
        content_type: "image/jpeg",
        size_bytes: 100,
        storage_path: path,
        thumbnail_path: path,
        huddl_id: huddl.id
      },
      actor: owner
    )

    Map.merge(context, %{conn: sign_in(context.conn, owner), group: group, huddl: huddl})
  end

  step "I open the group's huddlz in a browser to see that huddl", context do
    open(context, "/organize/#{context.group.slug}/huddlz")
  end

  step "I open the group's page in a browser to see that huddl", context do
    open(context, "/groups/#{context.group.slug}")
  end

  step "I open my agenda in a browser to see that huddl", context do
    open(context, "/agenda")
  end

  step "I open the huddl's page in a browser to see that huddl", context do
    open(context, "/groups/#{context.group.slug}/huddlz/#{context.huddl.id}")
  end

  step "the group's initials show where the cover would be", context do
    conn =
      assert_browser(context.conn, """
      (() => {
        const cover = document.querySelector('.cover-image[data-cover-url*="never-stored"]');
        if (cover?.dataset.coverState !== 'failed') return false;
        const place = cover.getBoundingClientRect();
        return [...cover.parentElement.querySelectorAll('span')].some(initials => {
          const shown = initials.getBoundingClientRect();
          return initials.textContent.trim() === 'QY' && shown.width > 0 && shown.height > 0 &&
            shown.left >= place.left && shown.right <= place.right &&
            shown.top >= place.top && shown.bottom <= place.bottom;
        });
      })()
      """)

    Map.put(context, :conn, conn)
  end

  defp open(context, path) do
    conn =
      context.conn
      |> visit(path)
      |> assert_has(".phx-connected")
      |> assert_has("*", text: context.huddl.title)

    Map.put(context, :conn, conn)
  end
end
