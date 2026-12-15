defmodule ArcadaWeb.AdminBragaLive do
  @moduledoc """
  Admin browser for the Braga municipality dataset (`/admin/braga`): per-source
  counts and text coverage, then items newest-first with source/kind/search
  filters. Opening an item shows its metadata and the extracted text. Behind the
  same edge gate as the rest of `/admin`; nothing here is public.
  """
  use ArcadaWeb, :live_view_admin

  alias Arcada.Municipalities.Braga
  alias Arcada.Municipalities.Braga.Pipeline

  @limit 100
  @preview_chars 6_000

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, limit: @limit)}

  @impl true
  def handle_params(params, _uri, socket) do
    source = blank(params["source"])
    kind = blank(params["kind"])
    q = blank(params["q"])
    open = params["open"] && Braga.get_item(params["open"])

    {:noreply,
     assign(socket,
       stats: Braga.stats(),
       digests: Pipeline.list_digests(7),
       open_summary: open && Pipeline.get_summary(open.id),
       runs: Map.new(Braga.runs(), &{&1.source, &1}),
       kinds: Braga.kinds(source),
       items: Braga.list_items(source: source, kind: kind, q: q, limit: @limit),
       source: source,
       kind: kind,
       q: q,
       open: open,
       page_title: "Braga"
     )}
  end

  @impl true
  def handle_event("filter", params, socket) do
    {:noreply, push_patch(socket, to: page_path(params["source"], params["kind"], params["q"]))}
  end

  defp page_path(source, kind, q, open \\ nil) do
    query =
      [source: blank(source), kind: blank(kind), q: blank(q), open: open]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    ~p"/admin/braga?#{query}"
  end

  defp blank(v) when v in [nil, ""], do: nil
  defp blank(v), do: v

  defp preview(%{raw_text: nil}), do: nil

  defp preview(%{raw_text: text}) do
    text
    |> String.replace(~r/[ \t]+/, " ")
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.slice(0, @preview_chars)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-5xl">
      <header class="border-b-2 border-rule-strong pb-4">
        <h1 class="font-display text-[1.75rem] font-semibold leading-tight text-ink">Braga</h1>
        <p class="mt-2 max-w-prose text-sm leading-relaxed text-muted">
          Collected municipality documents (Câmara, Assembleia Municipal, Diário da República Série II).
          Admin only; not shown on any public page.
        </p>
      </header>

      <section class="mt-6">
        <h2 class="border-b-2 border-rule-strong pb-2 text-[0.6875rem] font-semibold uppercase tracking-[0.1em] text-muted">
          Daily digests
        </h2>
        <p :if={@digests == []} class="mt-3 text-sm text-muted">
          No digests yet. Run <code>Braga.Pipeline.backfill/1</code> or enable BRAGA_DIGEST.
        </p>
        <article :for={d <- @digests} class="mt-4">
          <p class="text-xs tabular-nums text-muted">
            {d.date} · {d.model} · {length(d.item_ids)} items
          </p>
          <p :if={d.status == "empty"} class="text-sm text-muted">Nothing worth posting.</p>
          <div :if={d.status == "ready"}>
            <h3 class="font-display text-lg text-ink">{d.title}</h3>
            <p :if={d.intro} class="mt-1 text-sm text-ink">{d.intro}</p>
            <div :for={sec <- d.sections} class="mt-3">
              <h4 class="text-sm font-semibold text-ink">{sec["title"]}</h4>
              <ul class="mt-1 list-disc space-y-1 pl-5 text-sm text-ink">
                <li :for={e <- sec["entries"]}>
                  <strong :if={e["headline"]}>{e["headline"]}.</strong>
                  {e["text"]}
                  <.link
                    :for={id <- e["item_ids"]}
                    patch={~p"/admin/braga?open=#{id}"}
                    class="ml-1 text-xs text-primary hover:underline"
                  >
                    [{id}]
                  </.link>
                </li>
              </ul>
            </div>
          </div>
        </article>
      </section>

      <table class="mt-6 w-full text-sm">
        <thead class="text-left text-xs text-muted">
          <tr>
            <th class="py-1 pr-3 font-normal">Source</th>
            <th class="py-1 pr-3 text-right font-normal">Items</th>
            <th class="py-1 pr-3 font-normal">Dates</th>
            <th class="py-1 pr-3 text-right font-normal">PDF</th>
            <th class="py-1 pr-3 text-right font-normal">Text</th>
            <th class="py-1 font-normal">Last run</th>
          </tr>
        </thead>
        <tbody class="divide-y divide-border">
          <tr :for={s <- @stats} class="tabular-nums">
            <td class="py-1.5 pr-3">
              <.link
                patch={page_path(s.source, nil, nil)}
                class="text-ink hover:text-primary hover:underline"
              >
                {s.source}
              </.link>
            </td>
            <td class="py-1.5 pr-3 text-right">{s.items}</td>
            <td class="py-1.5 pr-3 text-muted">{s.oldest} – {s.newest}</td>
            <td class="py-1.5 pr-3 text-right">{s.with_pdf}</td>
            <td class="py-1.5 pr-3 text-right">{s.with_text}</td>
            <td class="py-1.5 text-xs text-muted">{last_run(@runs, s.source)}</td>
          </tr>
        </tbody>
      </table>

      <form id="braga-filter" phx-change="filter" class="mt-8 flex flex-wrap items-end gap-3">
        <div>
          <label class="block text-xs text-muted">Source</label>
          <select
            name="source"
            class="mt-1 rounded-md border border-border bg-bg px-2 py-1.5 text-sm text-ink"
          >
            <option value="">All</option>
            <option :for={s <- @stats} value={s.source} selected={@source == s.source}>
              {s.source}
            </option>
          </select>
        </div>
        <div>
          <label class="block text-xs text-muted">Kind</label>
          <select
            name="kind"
            class="mt-1 rounded-md border border-border bg-bg px-2 py-1.5 text-sm text-ink"
          >
            <option value="">All</option>
            <option :for={k <- @kinds} value={k} selected={@kind == k}>{k}</option>
          </select>
        </div>
        <div>
          <label class="block text-xs text-muted">Search</label>
          <input
            type="search"
            name="q"
            value={@q}
            phx-debounce="400"
            placeholder="title, number, summary"
            class="mt-1 rounded-md border border-border bg-bg px-2 py-1.5 text-sm text-ink"
          />
        </div>
        <.link
          :if={@source || @kind || @q}
          patch={~p"/admin/braga"}
          class="pb-1.5 text-sm font-medium text-muted hover:text-primary hover:underline"
        >
          Clear
        </.link>
      </form>

      <section class="mt-6">
        <h2 class="flex items-baseline justify-between border-b-2 border-rule-strong pb-2 text-[0.6875rem] font-semibold uppercase tracking-[0.1em] text-muted">
          <span>Items <span class="ml-1 font-normal tabular-nums">{length(@items)}</span></span>
          <span :if={length(@items) >= @limit} class="font-normal normal-case tracking-normal">
            showing first {@limit}
          </span>
        </h2>

        <p :if={@items == []} class="mt-4 text-sm text-muted">No items match these filters.</p>

        <ul class="mt-1 divide-y divide-border">
          <li :for={item <- @items} class="py-3">
            <.link
              patch={
                page_path(
                  @source,
                  @kind,
                  @q,
                  if(@open && @open.id == item.id, do: nil, else: item.id)
                )
              }
              class="group block"
            >
              <p class="text-base text-ink group-hover:text-primary group-hover:underline">
                {item.title || item.number || "—"}
              </p>
              <p class="mt-0.5 text-xs text-muted">
                {item.source} · {item.kind || "—"}
                <span :if={item.number}>· {item.number}</span>
                <span :if={item.published_at} class="tabular-nums">· {item.published_at}</span>
                <span :if={item.text_status}>· text: {item.text_status}</span>
              </p>
            </.link>

            <div
              :if={@open && @open.id == item.id}
              class="mt-3 rounded-md border border-border p-4 text-sm"
            >
              <div :if={@open_summary} class="mb-3 rounded-md bg-surface p-3">
                <p class="font-medium text-ink">{@open_summary.headline}</p>
                <p class="mt-1 text-ink">{@open_summary.summary}</p>
                <p class="mt-1 text-xs text-muted">
                  {@open_summary.relevance} · {@open_summary.category}
                  <span :if={@open_summary.routine}>· rotina</span>
                  <span :if={@open_summary.key_date}>· {@open_summary.key_date}</span>
                </p>
              </div>
              <p :if={item.summary} class="text-ink">{item.summary}</p>
              <p class="mt-2 flex flex-wrap gap-x-4 text-xs">
                <a
                  :if={item.source_url}
                  href={item.source_url}
                  target="_blank"
                  rel="noopener"
                  class="text-primary hover:underline"
                >Source page</a>
                <a
                  :if={item.pdf_url}
                  href={item.pdf_url}
                  target="_blank"
                  rel="noopener"
                  class="text-primary hover:underline"
                >Document</a>
              </p>
              <pre class="mt-3 overflow-x-auto whitespace-pre-wrap text-xs text-muted">{inspect(item.metadata, pretty: true, limit: 50)}</pre>
              <div :if={preview(item)} class="mt-3">
                <p class="text-xs text-muted">
                  Extracted text ({String.length(item.raw_text)} chars{if String.length(item.raw_text) >
                                                                            6_000,
                                                                          do: ", first 6000 shown"})
                </p>
                <pre class="mt-1 max-h-96 overflow-auto whitespace-pre-wrap text-xs text-ink">{preview(item)}</pre>
              </div>
            </div>
          </li>
        </ul>
      </section>
    </div>
    """
  end

  defp last_run(runs, source) do
    # Run rows are keyed by fetch name (editais), items by stored source (camara_editais).
    run = Enum.find_value(runs, fn {name, r} -> if String.ends_with?(source, name), do: r end)

    cond do
      is_nil(run) -> "—"
      run.last_error -> "error: " <> String.slice(run.last_error, 0, 60)
      true -> to_string(run.last_success_at)
    end
  end
end
