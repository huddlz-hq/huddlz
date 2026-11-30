defmodule Huddlz.Notifications.HuddlAccess do
  @moduledoc """
  Resolves private virtual access for the recipient when an email is built.
  Queued payloads are never trusted as a source of meeting links.
  """

  alias Huddlz.Communities

  @doc """
  The huddl as its recipient sees it, for the emails that are rebuilt from the
  current row. Read as the recipient: a read with no actor finds only huddlz
  anyone can open, so it would never find a members-only one. Raises when the
  recipient cannot open the huddl.
  """
  def for_recipient!(id, user) do
    huddl =
      id
      |> Communities.get_huddl!(actor: user, load: :visible_virtual_link)
      |> Ash.load!(:group, authorize?: false)

    %{huddl | virtual_link: huddl.visible_virtual_link}
  end

  def virtual_link(id, user) when is_binary(id) do
    case Communities.get_huddl(id, actor: user, load: :visible_virtual_link) do
      {:ok, huddl} -> huddl.visible_virtual_link
      {:error, _} -> nil
    end
  end

  def virtual_link(_id, _user), do: nil
end
