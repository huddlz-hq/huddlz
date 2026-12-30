defmodule Huddlz.Accounts.User.Errors.InboxBarred do
  @moduledoc """
  The address reaches a suspended person's inbox. Its message goes only to
  someone who has just proved the inbox is theirs, and names no other account.
  """
  use Splode.Error, fields: [], class: :invalid

  def message(_),
    do:
      "This email address can't be used on huddlz. If you think that's a mistake, write to support@huddlz.com."
end
