defmodule Huddlz.Notifications.Senders.OrganizerUpdateTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Notifications.Senders.OrganizerUpdate

  # "Å" and "✅" hold a byte that means "new line" to anything that reads bytes.
  test "names and emoji arrive as they were written, a paragraph for each line" do
    words = "Meet at Åsa’s ✅\r\n\r\nBring gloves 🧤\nand a hat"

    mail =
      OrganizerUpdate.build(generate(user()), %{
        "huddl_id" => Ecto.UUID.generate(),
        "huddl_title" => "Å-dal walk",
        "group_name" => "Walkers",
        "group_slug" => "walkers",
        "author_name" => "Åsa",
        "update_id" => Ecto.UUID.generate(),
        "update_body" => words
      })

    for body <- [mail.html_body, mail.text_body] do
      assert String.valid?(body)
      for line <- ["Meet at Åsa’s ✅", "Bring gloves 🧤", "and a hat"], do: assert(body =~ line)
    end
  end
end
