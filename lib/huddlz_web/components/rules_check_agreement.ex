defmodule HuddlzWeb.Components.RulesCheckAgreement do
  @moduledoc """
  What someone agrees to when they let an AI read their words before they're sent.
  The same points wherever we ask, so that nobody agrees to less than they're told.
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
        Claude, an AI made by Anthropic, reads what you write to other people here before it's sent. It looks for threats, harassment and scams.
      </p>
      <ul>
        <li>
          <.icon name="hero-paper-airplane" class="size-4" />
          <span>
            <strong>What Anthropic gets:</strong>
            your words, and what kind of message they are. Not your name, email or account, unless you write them.
          </span>
        </li>
        <li>
          <.icon name="hero-clock" class="size-4" />
          <span>
            <strong>How long it keeps them:</strong>
            normally up to 30 days. Up to 2 years if its own safety checks flag them, and longer if the law requires it. It doesn't train its AI on them.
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
        It can get things wrong. More in the <.link href={~p"/privacy"}>Privacy Policy</.link>.
      </p>
    </div>
    """
  end
end
