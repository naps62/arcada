defmodule ArcadaWeb.MunicipalityComponents do
  @moduledoc "Pieces shared by the municipality pages: preview ribbon, the national map and the locator."
  use Phoenix.Component
  use Phoenix.VerifiedRoutes, endpoint: ArcadaWeb.Endpoint, router: ArcadaWeb.Router

  import ArcadaWeb.CoreComponents, only: [icon: 1]

  alias Arcada.Municipalities

  @doc "Ribbon telling the reader the page is not linked or indexed yet. Remove at launch."
  def preview_ribbon(assigns) do
    ~H"""
    <div class="mn-preview">
      <.icon name="hero-eye-slash" class="size-4 shrink-0" />
      <span>
        <b>Pré-visualização privada.</b> Esta página ainda não está ligada nem indexada.
      </span>
    </div>
    """
  end

  @doc """
  The national map: one inline SVG path per municipality. Followed ones are links
  (focusable, filled); the rest are plain paths a click can select. The path
  list only depends on the followed slugs, so selecting does not resend it; the
  selection outline is a separate overlay path.
  """
  attr :followed, :list, required: true
  attr :selected, :string, default: nil
  attr :total, :integer, required: true

  def municipality_map(assigns) do
    assigns =
      assign(assigns, :selected_m, assigns.selected && Municipalities.get(assigns.selected))

    ~H"""
    <div id="municipality-map-box" class="mn-map-wrap" phx-hook="MapTip">
      <svg
        id="municipality-map"
        class="mn-map"
        viewBox="0 0 600 900"
        role="group"
        aria-label={"Mapa dos #{@total} municípios de Portugal. Os municípios a azul têm resumos."}
      >
        <rect class="inset" x="2" y="566" width="192" height="138" rx="4" />
        <text class="ilab" x="12" y="586">Açores</text>
        <rect class="inset" x="42" y="722" width="128" height="140" rx="4" />
        <text class="ilab" x="52" y="742">Madeira</text>
        <.map_paths slugs={Enum.map(@followed, & &1.slug)} />
        <path :if={@selected_m} class="m sel" d={@selected_m.d} />
        <g
          :for={{m, i} <- @followed |> Enum.sort_by(& &1.cy) |> Enum.with_index()}
          aria-hidden="true"
        >
          <circle class="halo" cx={m.cx} cy={m.cy} r="15" />
          <path
            class="lead"
            d={"M#{m.cx - 15},#{m.cy} L174,#{120 + i * 56 - 7} L156,#{120 + i * 56 - 7}"}
            fill="none"
          />
          <text class="lab" x="150" y={120 + i * 56} text-anchor="end">{m.name}</text>
        </g>
      </svg>
      <div id="municipality-tip" class="mn-tip" phx-update="ignore" hidden></div>
    </div>
    """
  end

  attr :slugs, :list, required: true

  defp map_paths(assigns) do
    ~H"""
    <%= for m <- Municipalities.all() do %>
      <a :if={m.slug in @slugs} href={"/municipios/#{m.slug}"} aria-label={"#{m.name}: ver resumos"}>
        <path
          class="m on"
          d={m.d}
          data-name={m.name}
          data-status="Ver resumos"
        />
      </a>
      <path
        :if={m.slug not in @slugs}
        class="m"
        d={m.d}
        data-name={m.name}
        data-status="Ainda sem resumos"
        phx-click="select"
        phx-value-slug={m.slug}
      />
    <% end %>
    """
  end

  @doc "The mainland silhouette with one municipality filled and haloed (decorative)."
  attr :slug, :string, required: true

  def locator(assigns) do
    assigns = assign(assigns, :target, Municipalities.get(assigns.slug))

    ~H"""
    <svg class="mn-locator" viewBox="196 8 396 884" aria-hidden="true">
      <path
        :for={m <- Municipalities.all()}
        :if={m.region == "continente"}
        class={if m.slug == @slug, do: "on", else: "m"}
        d={m.d}
      />
      <circle class="halo" cx={@target.cx} cy={@target.cy} r="34" />
    </svg>
    """
  end
end
