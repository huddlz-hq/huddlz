defmodule HuddlzWeb.LegalLive do
  @moduledoc """
  Public, versioned legal documents rendered from the approved Markdown source.
  """

  use HuddlzWeb, :live_view

  alias Huddlz.Legal

  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket), do: {:ok, socket}

  @impl true
  def handle_params(_params, _uri, socket) do
    document = Legal.document(socket.assigns.live_action)

    {:noreply,
     socket
     |> assign(:document, document)
     |> assign(:page_title, document.title)}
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
      <article id="legal-document" class="legal-document">
        <header class="legal-document-head">
          <.link navigate={~p"/help"} class="legal-back-link">← Help</.link>
          <h1>{@document.title}</h1>
          <p>Version {@document.version}</p>
        </header>

        <nav class="legal-document-nav" aria-label="Legal documents">
          <.link
            :for={
              {page, title, path} <- [
                {:terms, "Terms of Service", ~p"/terms"},
                {:conduct, "Code of Conduct", ~p"/code-of-conduct"},
                {:privacy, "Privacy Policy", ~p"/privacy"}
              ]
            }
            navigate={path}
            aria-current={@live_action == page && "page"}
          >
            {title}
          </.link>
        </nav>

        <details class="legal-contents">
          <summary>In this document</summary>
          <ul>
            <li :for={{{:heading, 2, text}, index} <- Enum.with_index(@document.blocks)}>
              <a href={"#legal-section-#{index}"}>{text}</a>
            </li>
          </ul>
        </details>

        <div class="legal-document-body">
          <.legal_block
            :for={{block, index} <- Enum.with_index(@document.blocks)}
            block={block}
            index={index}
          />
        </div>
      </article>
    </Layouts.app>
    """
  end

  attr :block, :any, required: true
  attr :index, :integer, required: true

  defp legal_block(assigns) do
    ~H"""
    <%= case @block do %>
      <% {:heading, 2, text} -> %>
        <h2 id={"legal-section-#{@index}"}>{text}</h2>
      <% {:heading, 3, text} -> %>
        <h3 id={"legal-subsection-#{@index}"}>{text}</h3>
      <% {:paragraph, text} -> %>
        <p>{text}</p>
      <% {:unordered_list, items} -> %>
        <ul>
          <li :for={item <- items}>{item}</li>
        </ul>
      <% {:ordered_list, items} -> %>
        <ol>
          <li :for={item <- items}>{item}</li>
        </ol>
    <% end %>
    """
  end
end
