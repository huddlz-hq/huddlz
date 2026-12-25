defmodule HuddlzWeb.HelpLive do
  @moduledoc """
  Public help directory with only working support, developer, legal, and source
  destinations. The API keys row shows only to people who can create keys.
  """

  use HuddlzWeb, :live_view

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_optional}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Help")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      return_to={@auth_return_to}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="help"
    >
      <.page_head title="Help" class="help-page-head">
        Get support, explore the APIs, or read the policies that keep huddlz useful.
      </.page_head>

      <div id="help-directory" class="help-directory">
        <.directory
          id="help-support"
          title="Support"
          sub="Talk to a person or report something that needs fixing."
        >
          <.help_link href="mailto:support@huddlz.com" title="Email support" action="Email">
            support@huddlz.com
          </.help_link>
          <.help_link
            href="https://github.com/huddlz-hq/huddlz/issues"
            target="_blank"
            rel="noopener noreferrer"
            title="Report a bug on GitHub"
            action="GitHub ↗"
          >
            Open an issue in the public huddlz repository.
          </.help_link>
        </.directory>

        <.directory
          id="help-developers"
          title="Developers"
          sub="Use the interfaces that are available today."
        >
          <.help_link navigate={~p"/help/agents"} title="Connect an agent" action="Set up →">
            Set up Claude Code, Codex or another MCP client with an API key.
          </.help_link>
          <.help_link
            :if={match?(%{confirmed_at: %DateTime{}}, @current_user)}
            navigate={~p"/profile/api-keys"}
            title="API keys"
            action="Manage →"
          >
            Create and revoke the keys scripts and agents use.
          </.help_link>
          <.help_link
            href={~p"/api/json/swaggerui"}
            target="_blank"
            rel="noopener"
            title="JSON:API explorer"
            action="Explore ↗"
          >
            Browse the OpenAPI schema and available JSON endpoints.
          </.help_link>
          <.help_link
            href={~p"/gql/playground"}
            target="_blank"
            rel="noopener"
            title="GraphQL playground"
            action="Open ↗"
          >
            Inspect the schema and run GraphQL operations.
          </.help_link>
          <.help_link
            href="https://github.com/huddlz-hq/huddlz"
            target="_blank"
            rel="noopener noreferrer"
            title="Source code"
            action="GitHub ↗"
          >
            Read the code, follow development, or contribute on GitHub.
          </.help_link>
        </.directory>

        <.directory
          id="help-legal"
          title="Legal and community"
          sub="The rules, responsibilities, and privacy commitments."
        >
          <.help_link navigate={~p"/terms"} title="Terms of Service" action="Read →">
            The agreement governing use of huddlz.
          </.help_link>
          <.help_link navigate={~p"/code-of-conduct"} title="Code of Conduct" action="Read →">
            How people are expected to treat each other.
          </.help_link>
          <.help_link navigate={~p"/privacy"} title="Privacy Policy" action="Read →">
            What huddlz collects, uses, shares, and retains.
          </.help_link>
        </.directory>

        <.panel id="help-about">
          <:head>
            <h2>About huddlz</h2>
          </:head>
          <div class="help-mission">
            <p>Real-life communities, easier to discover and organize.</p>
            <span>Built for gatherings small enough to feel personal and useful enough to last.</span>
          </div>
          <footer class="help-copyright">© 2026 huddlz. All rights reserved.</footer>
        </.panel>
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :sub, :string, required: true
  slot :inner_block, required: true

  defp directory(assigns) do
    ~H"""
    <.panel id={@id}>
      <:head>
        <div>
          <h2>{@title}</h2>
          <div class="panel-sub">{@sub}</div>
        </div>
      </:head>
      <div class="settings-list row-list">{render_slot(@inner_block)}</div>
    </.panel>
    """
  end

  attr :title, :string, required: true
  attr :action, :string, required: true, doc: "what following the link does"
  attr :rest, :global, include: ~w(href navigate target rel)
  slot :inner_block, required: true

  defp help_link(assigns) do
    ~H"""
    <.link class="row help-link-row" {@rest}>
      <div>
        <div class="row-title">{@title}</div>
        <div class="row-desc">{render_slot(@inner_block)}</div>
      </div>
      <.pill>{@action}</.pill>
    </.link>
    """
  end
end
