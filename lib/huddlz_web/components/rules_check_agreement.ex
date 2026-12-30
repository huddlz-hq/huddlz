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
        An AI service reads what you write to other people here before it's sent. It looks for threats, harassment and scams.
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
            normally up to 30 days. Longer if its own safety checks flag them or the law requires it. It doesn't train its AI on them.
          </span>
        </li>
        <li>
          <.icon name="hero-shield-exclamation" class="size-4" />
          <span>
            <strong>When a person reads them:</strong>
            if something reads as a threat or a risk to a child, it isn't sent. huddlz staff look at it, and we keep it for 2 years.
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
