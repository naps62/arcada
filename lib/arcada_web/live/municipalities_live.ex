defmodule ArcadaWeb.MunicipalitiesLive do
  @moduledoc """
  `/municipios`: every Portuguese municipality on a map, with the ones Arcada
  follows filled in and linking to their page. A search box (accent- and
  case-insensitive combobox) and an A–Z list by district are the non-map paths.

  Private for now: the route sits behind `ArcadaWeb.Plugs.PrivateHost`.
  """
  use ArcadaWeb, :live_view

  import ArcadaWeb.MunicipalityComponents

  alias Arcada.Municipalities

  @impl true
  def mount(_params, _session, socket) do
    followed = Municipalities.followed()
    updated = Map.new(followed, &{&1.slug, &1.feed.updated_at()})

    {:ok,
     assign(socket,
       page_title: "Municípios",
       page_description: "O que as câmaras municipais publicam, em linguagem simples.",
       page_robots: "noindex, nofollow",
       followed: followed,
       updated: updated,
       latest_update:
         updated |> Map.values() |> Enum.reject(&is_nil/1) |> Enum.max(DateTime, fn -> nil end),
       total: Municipalities.count(),
       districts: Municipalities.by_distrito(),
       query: "",
       options: [],
       active: -1,
       selected: nil
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    options = Municipalities.search(q)

    {:noreply,
     assign(socket, query: q, options: options, active: if(options == [], do: -1, else: 0))}
  end

  def handle_event("cb_key", %{"key" => key}, %{assigns: %{options: [_ | _] = opts}} = socket)
      when key in ["ArrowDown", "ArrowUp"] do
    step = if key == "ArrowDown", do: 1, else: -1
    {:noreply, assign(socket, active: Integer.mod(socket.assigns.active + step, length(opts)))}
  end

  def handle_event("cb_key", _params, socket), do: {:noreply, socket}

  # Enter in the combobox.
  def handle_event("choose", _params, %{assigns: %{options: opts, active: i}} = socket)
      when i >= 0 do
    {:noreply, choose(socket, Enum.at(opts, i))}
  end

  def handle_event("choose", _params, socket), do: {:noreply, socket}

  def handle_event("choose_option", %{"slug" => slug}, socket) do
    {:noreply, choose(socket, Municipalities.get(slug))}
  end

  # Click on a municipality that has no summaries yet: outline it and say so.
  def handle_event("select", %{"slug" => slug}, socket) do
    case Municipalities.get(slug) do
      nil -> {:noreply, socket}
      m -> {:noreply, assign(socket, selected: m.slug)}
    end
  end

  def handle_event("clear", _params, socket) do
    {:noreply, assign(socket, selected: nil, options: [], active: -1)}
  end

  defp choose(socket, nil), do: socket

  defp choose(socket, m) do
    if Municipalities.followed?(m) do
      push_navigate(socket, to: ~p"/municipios/#{m.slug}")
    else
      assign(socket, selected: m.slug, query: m.name, options: [], active: -1)
    end
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns, :selected_m, assigns.selected && Municipalities.get(assigns.selected))

    ~H"""
    <.preview_ribbon />

    <header class="mn-head">
      <p class="mn-kicker">Municípios</p>
      <h1>O que decidiu a tua câmara?</h1>
      <p class="mn-standfirst">
        Resumimos em linguagem simples o que as câmaras e assembleias municipais publicam: editais, deliberações, regulamentos e avisos. Começámos por Braga; os outros municípios chegam aos poucos.
      </p>
    </header>

    <div class="mn-count mn-kicker">
      <span>
        <b id="followed-count">{length(@followed)}</b> de <b>{@total}</b> municípios acompanhados
      </span>
      <span :if={@latest_update} class="mn-count-upd">
        Atualizado a {Municipalities.long_datetime(@latest_update)}
      </span>
    </div>

    <div class="mn-grid">
      <div class="mn-panel">
        <div class="mn-cb">
          <form id="municipality-search" phx-change="search" phx-submit="choose" autocomplete="off">
            <label class="mn-kicker" for="municipality-q">Procura o teu município</label>
            <div class="mn-field">
              <.icon name="hero-magnifying-glass" class="mn-field-icon" />
              <input
                id="municipality-q"
                type="text"
                name="q"
                value={@query}
                role="combobox"
                aria-expanded={to_string(@options != [] or @query != "")}
                aria-controls="municipality-options"
                aria-autocomplete="list"
                aria-activedescendant={@active >= 0 && "opt-#{@active}"}
                autocomplete="off"
                phx-debounce="100"
                phx-keydown="cb_key"
                placeholder="ex.: Guimarães"
              />
            </div>
          </form>
          <ul
            :if={@query != "" and @selected == nil}
            id="municipality-options"
            role="listbox"
            aria-label="Municípios"
          >
            <li
              :for={{m, i} <- Enum.with_index(@options)}
              id={"opt-#{i}"}
              role="option"
              aria-selected={to_string(i == @active)}
              class={Municipalities.followed?(m) && "on"}
              phx-click="choose_option"
              phx-value-slug={m.slug}
            >
              <span>
                <span class="mn-nm">{highlight_pre(m.name, @query)}<mark>{highlight_mid(m.name, @query)}</mark>{highlight_post(
                  m.name,
                  @query
                )}</span>
                <span class="mn-ds">{m.distrito}</span>
              </span>
              <span class="mn-st">
                {if Municipalities.followed?(m), do: "Ver resumos", else: "Sem resumos"}
              </span>
            </li>
            <li :if={@options == []} class="none">Nenhum município com “{@query}”.</li>
          </ul>
        </div>

        <div :if={@selected_m} id="selection-note" class="mn-sel" aria-live="polite">
          <div>
            <div class="t">{@selected_m.name}</div>
            <p>
              {Municipalities.distrito_label(@selected_m)}. Ainda não acompanhamos este município.
            </p>
          </div>
          <button type="button" phx-click="clear" aria-label="Fechar">
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </div>

        <section class="mn-followed" aria-labelledby="followed-h">
          <h2 class="mn-kicker" id="followed-h">Já acompanhamos</h2>
          <ul>
            <li :for={m <- @followed}>
              <.link navigate={~p"/municipios/#{m.slug}"}>
                <span>
                  <span class="n">{m.name}</span>
                  <span class="d">
                    {Municipalities.distrito_label(m)}<span :if={@updated[m.slug]}> · atualizado {Municipalities.short_date(
                      @updated[m.slug]
                    )}</span>
                  </span>
                </span>
                <.icon name="hero-arrow-right" class="ico" />
              </.link>
            </li>
          </ul>
          <p class="mn-soon">Os restantes {@total - length(@followed)} ainda não têm resumos.</p>
        </section>

        <section class="mn-legend" aria-labelledby="legend-h">
          <h2 class="mn-kicker" id="legend-h">Legenda</h2>
          <ul>
            <li>
              <span class="sw on" aria-hidden="true"></span> Com resumos — abre a página do município
            </li>
            <li><span class="sw off" aria-hidden="true"></span> Ainda sem resumos</li>
          </ul>
        </section>
      </div>

      <div class="mn-mapbox">
        <.municipality_map followed={@followed} selected={@selected} total={@total} />
        <p class="mn-maphint">
          Toca num município a azul para ver os resumos.<br />
          <span>Limites: CAOP, Direção-Geral do Território.</span>
        </p>
      </div>
    </div>

    <details class="mn-all" id="all-municipalities">
      <summary class="mn-kicker">
        <.icon name="hero-chevron-right-micro" class="chev" /> Todos os municípios, por distrito
      </summary>
      <div class="mn-dists">
        <section :for={{distrito, ms} <- @districts} class="mn-dist">
          <h3 class="mn-kicker">{distrito}</h3>
          <ul>
            <li :for={m <- ms}>
              <.link :if={Municipalities.followed?(m)} navigate={~p"/municipios/#{m.slug}"}>
                {m.name}
              </.link>
              <span :if={!Municipalities.followed?(m)}>{m.name}</span>
            </li>
          </ul>
        </section>
      </div>
    </details>

    <div phx-window-keydown="clear" phx-key="Escape"></div>
    """
  end

  # Split a name around the first accent-insensitive match of the query.
  defp match_range(name, query) do
    f = Municipalities.fold(String.trim(query))
    n = Municipalities.fold(name)

    with true <- f != "" and String.length(n) == String.length(name),
         {i, _} <- :binary.match(n, f) do
      i = String.length(binary_part(n, 0, i))
      {i, String.length(f)}
    else
      _ -> nil
    end
  end

  defp highlight_pre(name, q) do
    case match_range(name, q) do
      {i, _} -> String.slice(name, 0, i)
      nil -> name
    end
  end

  defp highlight_mid(name, q) do
    case match_range(name, q) do
      {i, len} -> String.slice(name, i, len)
      nil -> ""
    end
  end

  defp highlight_post(name, q) do
    case match_range(name, q) do
      {i, len} -> String.slice(name, i + len, String.length(name))
      nil -> ""
    end
  end
end
