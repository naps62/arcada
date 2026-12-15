defmodule ArcadaWeb.Layouts do
  @moduledoc """
  This module holds different layouts used by your application.

  See the `layouts` directory for all templates available.
  The "root" layout is a skeleton rendered as part of the
  application router. The "app" layout is set as the default
  layout on both `use ArcadaWeb, :controller` and
  `use ArcadaWeb, :live_view`.
  """
  use ArcadaWeb, :html

  alias Phoenix.LiveView.JS

  embed_templates "layouts/*"

  # Sidebar sections for the admin shell. Adding a page = add a route + one
  # entry here (see issue #29). `:external` marks the seam where the link leaves
  # the app shell into Kaffy's own chrome.
  @admin_nav [
    %{
      section: :settings,
      label: "Model settings",
      path: "/admin",
      icon: "hero-adjustments-horizontal"
    },
    %{
      section: :acts,
      label: "Acts",
      path: "/admin/acts",
      icon: "hero-newspaper"
    },
    %{
      section: :braga,
      label: "Braga",
      path: "/admin/braga",
      icon: "hero-building-library"
    },
    %{
      section: :jobs,
      label: "Jobs",
      path: "/admin/jobs",
      icon: "hero-queue-list",
      external: true
    },
    %{
      section: :db,
      label: "Database",
      path: "/admin/db",
      icon: "hero-circle-stack",
      external: true
    }
  ]

  @doc """
  Left-hand navigation for the admin shell. Highlights the section matching
  `current_path`; renders as a static column on desktop and an off-canvas
  drawer (toggled by the header hamburger) on narrow screens.
  """
  attr :current_path, :string, default: nil
  attr :id, :string, default: "admin-sidebar"

  def admin_sidebar(assigns) do
    assigns =
      assign(assigns, :nav, @admin_nav)
      |> assign(:active, admin_section(assigns.current_path))

    ~H"""
    <div
      id={@id <> "-overlay"}
      class="fixed inset-0 z-30 hidden bg-ink/40 backdrop-blur-sm lg:hidden"
      phx-click={hide_admin_sidebar(@id)}
      aria-hidden="true"
    >
    </div>

    <aside
      id={@id}
      class="fixed inset-y-0 left-0 z-40 hidden w-64 -translate-x-full transform border-r border-border bg-surface transition-transform duration-200 ease-out-quart lg:sticky lg:top-14 lg:z-0 lg:block lg:h-[calc(100dvh-3.5rem)] lg:translate-x-0"
    >
      <div class="flex h-14 items-center justify-between border-b border-border px-4 lg:hidden">
        <span class="text-[0.6875rem] font-semibold uppercase tracking-[0.14em] text-muted">
          Navigation
        </span>
        <button
          type="button"
          class="inline-flex size-8 items-center justify-center rounded-md text-muted transition-colors hover:bg-bg hover:text-ink"
          phx-click={hide_admin_sidebar(@id)}
          aria-label="Close navigation"
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
      </div>

      <nav class="flex flex-col gap-0.5 p-3" aria-label="Admin sections">
        <.link
          :for={item <- @nav}
          {admin_nav_target(item)}
          class={[
            "group flex items-center gap-3 rounded-md px-3 py-2 text-[0.875rem] font-medium transition-colors duration-150 ease-out-quart",
            @active == item.section && "bg-ink text-bg",
            @active != item.section && "text-muted hover:bg-bg hover:text-ink"
          ]}
          aria-current={@active == item.section && "page"}
        >
          <.icon name={item.icon} class="size-4 shrink-0" />
          <span class="flex-1">{item.label}</span>
          <.icon
            :if={item[:external]}
            name="hero-arrow-top-right-on-square-micro"
            class={"size-3.5 shrink-0 #{if @active == item.section, do: "text-bg/70", else: "text-muted/60"}"}
          />
        </.link>
      </nav>
    </aside>
    """
  end

  @doc "JS command: reveal the off-canvas admin sidebar (mobile)."
  def show_admin_sidebar(id \\ "admin-sidebar") do
    JS.remove_class("hidden -translate-x-full", to: "##{id}")
    |> JS.remove_class("hidden", to: "##{id}-overlay")
  end

  @doc "JS command: hide the off-canvas admin sidebar (mobile)."
  def hide_admin_sidebar(id \\ "admin-sidebar") do
    JS.add_class("-translate-x-full", to: "##{id}")
    |> JS.add_class("hidden", to: "##{id}-overlay")
  end

  # Which sidebar section owns the current path. Everything under /admin/db is
  # Kaffy's territory; the rest of /admin is the custom console.
  defp admin_section("/admin/db" <> _), do: :db
  defp admin_section("/admin/jobs" <> _), do: :jobs
  defp admin_section("/admin/acts" <> _), do: :acts
  defp admin_section("/admin/braga" <> _), do: :braga
  defp admin_section(_), do: :settings

  # Kaffy (external) pages render their own full chrome, so open them in a new
  # tab and keep the admin console tab put. In-app sections use live navigation.
  defp admin_nav_target(%{external: true, path: path}),
    do: [href: path, target: "_blank", rel: "noopener"]

  defp admin_nav_target(%{path: path}), do: [navigate: path]

  @doc """
  Three-way theme control: auto / light / dark.

  Client-only — a small LiveView hook (`ThemeToggle`) persists the choice in
  `localStorage` and drives `window.__applyTheme/1` (defined inline in the root
  layout for no-flash startup). The server always renders the "auto" default;
  `phx-update="ignore"` hands the subtree to the hook so its live state survives
  re-renders and navigation.
  """
  attr :class, :string, default: nil

  def theme_toggle(assigns) do
    ~H"""
    <div
      id="theme-toggle"
      phx-hook="ThemeToggle"
      phx-update="ignore"
      role="group"
      aria-label="Tema"
      class={[
        "flex items-center gap-0.5 rounded-full border border-border bg-surface/50 p-0.5",
        @class
      ]}
    >
      <button
        :for={
          {value, icon, label} <- [
            {"auto", "hero-computer-desktop-micro", "Automático (segue o sistema)"},
            {"light", "hero-sun-micro", "Claro"},
            {"dark", "hero-moon-micro", "Escuro"}
          ]
        }
        type="button"
        data-theme-option={value}
        aria-pressed="false"
        title={label}
        aria-label={"Tema: #{label}"}
        class="flex size-6 items-center justify-center rounded-full text-muted transition-colors duration-150 ease-out-quart hover:text-ink aria-pressed:bg-ink aria-pressed:text-bg sm:size-7"
      >
        <.icon name={icon} class="size-3.5" />
      </button>
    </div>
    """
  end

  @doc """
  Umami analytics config, or `nil` when not configured.

  Returns `%{script_url: ..., website_id: ...}` only when both
  `UMAMI_SCRIPT_URL` and `UMAMI_WEBSITE_ID` are set (see `config/runtime.exs`).
  When `nil` the root layout omits the tracking tag entirely — so dev and the
  VPN-gated deployment stay untracked, and analytics only loads once the public
  build is configured.
  """
  def umami do
    cfg = Application.get_env(:arcada, :umami, [])

    case {cfg[:script_url], cfg[:website_id]} do
      {url, id} when is_binary(url) and is_binary(id) ->
        %{script_url: url, website_id: id}

      _ ->
        nil
    end
  end
end
