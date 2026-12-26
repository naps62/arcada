defmodule ArcadaWeb.NotFoundError do
  @moduledoc "Raised by a LiveView mount to answer 404."
  defexception message: "not found", plug_status: 404
end

defmodule ArcadaWeb.MunicipalityLive do
  @moduledoc """
  `/municipios/:slug`: the summaries Arcada wrote from one municipality's own
  data, laid out like the homepage register (day sections, ruled stories). Today
  only Braga is followed; its digests come from `Arcada.Municipalities.Braga.Feed`.
  A slug that is unknown or not followed is a 404.

  Private for now: the route sits behind `ArcadaWeb.Plugs.PrivateHost`.
  """
  use ArcadaWeb, :live_view

  import ArcadaWeb.MunicipalityComponents

  alias Arcada.Municipalities

  @sources %{
    "camara_editais" => "Câmara",
    "camara_atas" => "Câmara",
    "camara_regulamentos" => "Câmara",
    "codigo_regulamentar" => "Câmara",
    "news_rss_1" => "Câmara",
    "am_wp" => "Assembleia Municipal",
    "dre2" => "DR 2.ª série"
  }

  @kinds %{
    "edital" => "Edital",
    "ata" => "Ata",
    "ordem_de_trabalhos" => "Ordem de trabalhos",
    "regulamento" => "Regulamento",
    "noticia" => "Notícia"
  }

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    municipality =
      case Municipalities.fetch_followed(slug) do
        {:ok, m} -> m
        :error -> raise ArcadaWeb.NotFoundError, "municipality #{inspect(slug)} is not followed"
      end

    feed = municipality.feed
    digests = feed.digests()

    {:ok,
     assign(socket,
       page_title: municipality.name,
       page_description:
         "O que a Câmara e a Assembleia Municipal de #{municipality.name} publicaram, em linguagem simples.",
       page_robots: "noindex, nofollow",
       municipality: municipality,
       feed: feed,
       digests: digests,
       themes: feed.theme_counts(digests),
       updated_at: feed.updated_at(),
       theme: nil,
       pending: [],
       groups: []
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    %{digests: digests, themes: themes, feed: feed} = socket.assigns

    theme =
      case params["tema"] do
        nil -> nil
        "" -> nil
        slug -> Enum.find_value(themes, slug, fn {t, _} -> slugify(t) == slug && t end)
      end

    {first, rest} = digests |> feed.filter(theme) |> Enum.split(feed.page_size())

    {:noreply,
     assign(socket,
       theme: theme,
       pending: rest,
       groups: feed.days(first, theme)
     )}
  end

  @impl true
  def handle_event("load-more", _params, %{assigns: %{pending: [_ | _] = pending}} = socket) do
    %{feed: feed, theme: theme, groups: groups} = socket.assigns
    {next, rest} = Enum.split(pending, feed.page_size())
    {:noreply, assign(socket, pending: rest, groups: groups ++ feed.days(next, theme))}
  end

  def handle_event("load-more", _params, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.preview_ribbon />

    <.link navigate={~p"/municipios"} class="mn-back mn-kicker">
      <.icon name="hero-arrow-left-micro" class="size-3.5" /> Municípios
    </.link>

    <div class="mn-head-grid">
      <header class="mn-head">
        <p class="mn-kicker">Município · {Municipalities.distrito_label(@municipality)}</p>
        <h1>{@municipality.name}</h1>
        <p class="mn-standfirst">
          O que a Câmara e a Assembleia Municipal de {@municipality.name} publicaram, em linguagem simples. Cada resumo liga ao documento oficial.
        </p>
      </header>
      <.locator slug={@municipality.slug} />
    </div>

    <dl class="mn-prov">
      <div>
        <dt>Fontes</dt>
        <dd>
          Câmara Municipal (editais, atas, regulamentos, notícias) · Assembleia Municipal · Diário da República, 2.ª&nbsp;série
        </dd>
      </div>
      <div :if={@updated_at}>
        <dt>Atualizado</dt>
        <dd>{Municipalities.long_datetime(@updated_at)}</dd>
      </div>
      <div>
        <span class="mn-flag"><.icon name="hero-cpu-chip-micro" class="size-3.5" /> não revisto</span>
        <span>Resumos automáticos, ainda não revistos. Não é aconselhamento jurídico.</span>
      </div>
    </dl>

    <section aria-label="Filtros" class="mn-filters">
      <div class="mn-frow">
        <span id="filtro-tema">Tema</span>
        <nav aria-labelledby="filtro-tema">
          <ul>
            <li>
              <.theme_link
                label="Tudo"
                patch={~p"/municipios/#{@municipality.slug}"}
                active={is_nil(@theme)}
              />
            </li>
            <li :for={{title, n} <- @themes}>
              <.theme_link
                label={title}
                count={n}
                patch={~p"/municipios/#{@municipality.slug}?#{[tema: slugify(title)]}"}
                active={@theme == title}
              />
            </li>
          </ul>
        </nav>
      </div>
    </section>

    <div :if={@digests == []} class="mn-empty">
      <.icon name="hero-document-magnifying-glass" class="mx-auto size-8" />
      <p>Ainda não há resumos para {@municipality.name}.</p>
      <small>Os documentos estão a ser recolhidos. O primeiro resumo aparece no dia útil seguinte.</small>
    </div>

    <div :if={@digests != [] and @groups == []} class="mn-empty">
      <.icon name="hero-document-magnifying-glass" class="mx-auto size-8" />
      <p>Nada a mostrar em “{@theme}”.</p>
      <small>
        <.link patch={~p"/municipios/#{@municipality.slug}"} class="mn-textlink">Ver tudo</.link>
      </small>
    </div>

    <section :for={day <- @groups} class="mn-day" id={"day-#{day.date}"}>
      <div class="mn-day-head">
        <h2><time datetime={Date.to_iso8601(day.date)}>{format_pt_date(day.date)}</time></h2>
        <span>{count_label(length(day.entries))}</span>
      </div>

      <p :if={day.entries == [] and @theme == nil} class="mn-empty-day">
        Nada de relevante neste dia.
      </p>

      <ul :if={day.entries != []} class="mn-stories">
        <li :for={entry <- day.entries}>
          <article class="mn-story">
            <p class="mn-kicker">{entry.section}</p>
            <h3>
              <a
                :if={entry.items != [] and hd(entry.items).source_url}
                href={hd(entry.items).source_url}
                target="_blank"
                rel="noopener"
              >
                {entry.headline}
              </a>
              <span :if={entry.items == [] or !hd(entry.items).source_url}>{entry.headline}</span>
            </h3>
            <p class="sf">{entry.text}</p>
            <div class="foot">
              <.doc_links :for={item <- entry.items} item={item} />
            </div>
          </article>
        </li>
      </ul>

      <details :if={day.routine != []} class="mn-routine">
        <summary>
          <.icon name="hero-chevron-right-micro" class="chev" />
          {length(day.routine)} {if length(day.routine) == 1,
            do: "documento de rotina",
            else: "documentos de rotina"} sem resumo
        </summary>
        <ul>
          <li :for={r <- day.routine}>
            <a
              class="mn-brief"
              href={r.item.source_url || "#"}
              target="_blank"
              rel="noopener"
            >
              <span class="t">{r.headline}</span>
              <span class="m">{source_label(r.item)} · {doc_label(r.item)}</span>
            </a>
          </li>
        </ul>
      </details>
    </section>

    <div
      :if={@pending != []}
      id="feed-sentinel"
      phx-viewport-bottom="load-more"
      phx-throttle="300"
      class="pb-24"
    >
    </div>

    <p :if={@pending == [] and @groups != []} class="mn-end">
      Início do arquivo · {format_pt_date(List.last(@groups).date)}
    </p>
    """
  end

  attr :label, :string, required: true
  attr :patch, :string, required: true
  attr :active, :boolean, default: false
  attr :count, :integer, default: nil

  defp theme_link(assigns) do
    ~H"""
    <.link patch={@patch} class="mn-slink" aria-current={to_string(@active)}>
      <span class="l">{@label}</span>
      <span :if={@count} class="n">{@count}</span>
    </.link>
    """
  end

  attr :item, :map, required: true

  defp doc_links(assigns) do
    ~H"""
    <span class="doc">
      <span class="src">{source_label(@item)}</span>
      <a :if={@item.source_url} href={@item.source_url} target="_blank" rel="noopener">
        {doc_label(@item)} <.icon name="hero-arrow-top-right-on-square-micro" class="size-3.5" />
      </a>
      <span :if={!@item.source_url}>{doc_label(@item)}</span>
    </span>
    <a
      :if={@item.pdf_url && @item.pdf_url != @item.source_url}
      href={@item.pdf_url}
      target="_blank"
      rel="noopener"
    >
      <.icon name="hero-document-text-micro" class="size-3.5" /> PDF
    </a>
    """
  end

  defp count_label(0), do: "sem resumos"
  defp count_label(1), do: "1 resumo"
  defp count_label(n), do: "#{n} resumos"

  @doc false
  def source_label(%{source: source}), do: Map.get(@sources, source, source)

  @doc false
  def doc_label(%{kind: kind, number: number, source: source}) do
    base = Map.get(@kinds, kind) || if(kind in [nil, ""], do: "Documento", else: kind)

    cond do
      number in [nil, ""] -> base
      source == "dre2" -> "#{base} n.º #{number}"
      true -> "#{base} #{number}"
    end
  end

  @doc false
  def slugify(text),
    do: text |> Municipalities.fold() |> String.replace(~r/[^a-z0-9]+/, "-") |> String.trim("-")
end
