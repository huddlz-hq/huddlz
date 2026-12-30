defmodule HuddlzWeb.Components.RulesCheckAgreement do
  @moduledoc """
  What someone agrees to when they let an AI read their words before they're sent.
  The same points wherever we ask, so that nobody agrees to less than they're told.

  They name no company, so that we can change to another one without asking everyone
  again. That only holds while all of this is true of the new one too. The Privacy
  Policy names the one we use.
  """
  use Phoenix.Component

  import HuddlzWeb.Components.Icon

  use Phoenix.VerifiedRoutes,
    endpoint: HuddlzWeb.Endpoint,
    router: HuddlzWeb.Router,
    statics: HuddlzWeb.static_paths()

  attr :id, :string, required: true

  def rules_check_points(assigns) do
    ~H"""
    <div id={@id} class="check-points">
      <p>
        When you send something to other people here, your words go to an AI service first. It looks for threats, harassment, scams and other things our rules don't allow.
      </p>
      <ul>
        <li>
          <.icon name="hero-paper-airplane" class="size-4" />
          <span>
            <strong>What it gets:</strong>
            your words, and what kind of message they are. Not your name, email or account, unless you write them.
          </span>
        </li>
        <li>
          <.icon name="hero-clock" class="size-4" />
          <span>
            <strong>How long it keeps them:</strong>
            normally up to 30 days. The AI company can keep them longer to prevent harm, enforce its rules or follow the law. It doesn't train its AI on them.
          </span>
        </li>
        <li>
          <.icon name="hero-shield-exclamation" class="size-4" />
          <span>
            <strong>Who can read them:</strong>
            approved people working for the AI company can, for example to look into abuse. If something reads as a threat or a risk to a child, it isn't sent. huddlz staff look at it, and we keep it for 2 years.
          </span>
        </li>
      </ul>
      <p class="muted">
        It can get things wrong. Our <.link href={~p"/privacy"}>Privacy Policy</.link>
        says which AI company we use.
      </p>
    </div>
    """
  end
end
