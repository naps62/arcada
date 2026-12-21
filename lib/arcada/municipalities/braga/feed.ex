defmodule Arcada.Municipalities.Braga.Feed do
  @moduledoc """
  Read side of the Braga digests, for the municipality page. It only reads what
  the pipeline already wrote (`Digest`, `Item`, `Summary`); nothing is regenerated.

  `digests/0` loads every digest row (one per publication day, newest first; a
  few hundred a year at most) without the LLM bookkeeping columns. Theme counts,
  filtering and paging then run in memory, and `days/2` hydrates one page with
  its items in two queries.
  """
  import Ecto.Query

  alias Arcada.Municipalities.Braga.{Digest, Item, Summary}
  alias Arcada.Repo

  @page_size 10

  # Display order of the "Tema" filter (the section titles `DigestBuilder` writes).
  @theme_order [
    "Trânsito e mobilidade",
    "Urbanismo e obras",
    "Habitação",
    "Ambiente",
    "Ação social",
    "Saúde",
    "Educação",
    "Cultura",
    "Desporto",
    "Finanças e taxas",
    "Regulamentos",
    "Concursos e pessoal",
    "Outros avisos"
  ]

  def page_size, do: @page_size

  @doc "When the newest digest was generated (UTC), or nil with no digests."
  def updated_at, do: Repo.one(from d in Digest, select: max(d.generated_at))

  @doc "Every digest, newest first, with just the columns the page needs."
  def digests do
    Repo.all(
      from d in Digest,
        order_by: [desc: d.date],
        select: struct(d, [:id, :date, :status, :sections, :item_ids, :omitted_item_ids])
    )
  end

  @doc "`[{title, entry_count}]` across all digests, in display order."
  def theme_counts(digests) do
    counts =
      for d <- digests, s <- d.sections, reduce: %{} do
        acc ->
          Map.update(
            acc,
            s["title"],
            length(s["entries"] || []),
            &(&1 + length(s["entries"] || []))
          )
      end

    known = for t <- @theme_order, Map.has_key?(counts, t), do: {t, counts[t]}
    other = for {t, n} <- Enum.sort(counts), t not in @theme_order, do: {t, n}
    known ++ other
  end

  @doc "Digests that have at least one entry under `theme` (all of them for nil)."
  def filter(digests, nil), do: digests
  def filter(digests, theme), do: Enum.filter(digests, &(entries(&1, theme) != []))

  @doc """
  Hydrate digests into display days. With a `theme`, only that section's entries
  are kept and the routine list is dropped.

  Each day is `%{date, status, entries, routine}`; an entry is
  `%{section, headline, text, items}` and a routine row is `%{item, headline}`.
  """
  def days(digests, theme \\ nil) do
    entries_by_digest = Map.new(digests, &{&1.id, entries(&1, theme)})
    routine_ids = if theme, do: [], else: Enum.flat_map(digests, & &1.omitted_item_ids)

    entry_ids =
      entries_by_digest |> Map.values() |> List.flatten() |> Enum.flat_map(& &1["item_ids"])

    items = items_by_id(entry_ids ++ routine_ids)
    headlines = headlines_by_item(routine_ids)

    for d <- digests do
      %{
        date: d.date,
        status: d.status,
        entries:
          for e <- entries_by_digest[d.id] do
            %{
              section: e.section,
              headline: e["headline"],
              text: e["text"],
              items: for(id <- e["item_ids"], item = items[id], do: item)
            }
          end,
        routine:
          if(theme,
            do: [],
            else:
              for(
                id <- d.omitted_item_ids,
                item = items[id],
                do: %{item: item, headline: headlines[id] || item.title}
              )
          )
      }
    end
  end

  # A digest's entries (optionally one section's), each tagged with its section
  # title under `:section`. Entries come out of jsonb as string-keyed maps.
  defp entries(digest, theme) do
    for s <- digest.sections,
        theme == nil or s["title"] == theme,
        e <- s["entries"] || [] do
      e |> Map.put("item_ids", e["item_ids"] || []) |> Map.put(:section, s["title"])
    end
  end

  defp items_by_id([]), do: %{}

  defp items_by_id(ids) do
    Repo.all(from i in Item, where: i.id in ^Enum.uniq(ids), select: i)
    |> Map.new(&{&1.id, &1})
  end

  defp headlines_by_item([]), do: %{}

  defp headlines_by_item(ids) do
    Repo.all(
      from s in Summary,
        where: s.item_id in ^Enum.uniq(ids) and not is_nil(s.headline),
        order_by: [asc: s.generated_at],
        select: {s.item_id, s.headline}
    )
    |> Map.new()
  end
end
