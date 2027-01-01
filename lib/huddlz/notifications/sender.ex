defmodule Huddlz.Notifications.Sender do
  @moduledoc """
  Behaviour every notification email sender implements.

  Senders are pure builders. They receive a user and a payload, and return a
  `Swoosh.Email`. They do not decide whether to send (the orchestrator does)
  and they do not call the mailer (the orchestrator does). This keeps senders
  trivially testable: assert the email looks right, no mocks needed.

  See `Huddlz.Notifications` for the orchestrator and `Huddlz.Notifications.Triggers`
  for the registry that maps trigger atoms to their sender modules.

  See `docs/notifications.md` § Sender conventions for the rules every sender
  follows (HTML escaping, footer, recovery-advice, test floor).
  """

  use HuddlzWeb, :verified_routes

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications.{Footer, HuddlAccess, ICS, Layout, Triggers}

  @callback build(user :: User.t(), payload :: map()) :: Swoosh.Email.t()

  @doc """
  The email `spec` describes (see `Huddlz.Notifications.Layout`), addressed to
  `user`. Without a title it is headed by its subject, and without a footer it
  gets the one its trigger's category calls for.
  """
  @spec email(User.t(), Triggers.t(), map()) :: Swoosh.Email.t()
  def email(user, trigger, spec) do
    footer =
      if Triggers.fetch!(trigger).category == :activity,
        do: Footer.activity(user, trigger),
        else: Footer.account()

    %{to: user.email, title: spec.subject, footer: footer} |> Map.merge(spec) |> Layout.email()
  end

  @doc """
  An email about the huddl the payload names, read again so it shows what its
  recipient may see now, with the live calendar file attached. `spec` is
  called with the huddl and the address of its page.
  """
  @spec huddl_email(User.t(), Triggers.t(), map(), (struct(), String.t() -> map())) ::
          Swoosh.Email.t()
  def huddl_email(user, trigger, %{"huddl_id" => id}, spec) when is_binary(id) do
    huddl = HuddlAccess.for_recipient!(id, user)
    huddl_url = url(~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}")
    shared = %{facts: Layout.huddl_facts(huddl), action: {"Open the huddl", huddl_url}}

    user
    |> email(trigger, Map.merge(shared, spec.(huddl, huddl_url)))
    |> attach_calendar(ICS.event_for(huddl))
  end

  def huddl_email(_user, trigger, _payload, _spec) do
    raise ArgumentError,
          "#{inspect(trigger)} requires payload key \"huddl_id\" with a binary UUID"
  end

  @doc "Attaches the calendar file `Huddlz.Notifications.ICS` made."
  @spec attach_calendar(Swoosh.Email.t(), {String.t(), String.t()}) :: Swoosh.Email.t()
  def attach_calendar(email, {filename, content}) do
    attachment =
      Swoosh.Attachment.new({:data, content}, filename: filename, content_type: "text/calendar")

    Swoosh.Email.attachment(email, attachment)
  end

  @doc "The payload's text under `key`, or `fallback` when it carries none."
  @spec text(map(), String.t(), String.t()) :: String.t()
  def text(payload, key, fallback),
    do: if(is_binary(payload[key]), do: payload[key], else: fallback)

  @doc "`a` or `an`, whichever goes before `word`."
  @spec article(String.t() | atom()) :: String.t()
  def article(word) do
    if String.starts_with?(to_string(word), ["a", "e", "i", "o", "u"]), do: "an", else: "a"
  end
end
