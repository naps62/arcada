defmodule Arcada.Municipalities.Braga.DigestBuilder do
  @moduledoc """
  Deterministic layout of a daily digest from item summaries. The structure is
  built in code because a small local model cannot be trusted to emit nested JSON
  and to dedupe reliably; the model only writes the post's title and intro
  (`Prompts.headline_*`).

  Steps, in order:

    1. drop items triaged `baixa`;
    2. cluster near-duplicates (same act under two sources, or a run of
       near-identical notices) by headline word overlap;
    3. group clusters into sections by category, most relevant section first;
    4. cap each section, folding the overflow into one "mais N" entry.
  """

  @similarity 0.6
  @max_entries 8

  @section_titles %{
    "urbanismo" => "Urbanismo e obras",
    "obras" => "Urbanismo e obras",
    "mobilidade" => "Trânsito e mobilidade",
    "ambiente" => "Ambiente",
    "habitacao" => "Habitação",
    "saude" => "Saúde",
    "educacao" => "Educação",
    "cultura" => "Cultura",
    "desporto" => "Desporto",
    "acao_social" => "Ação social",
    "financas" => "Finanças e taxas",
    "regulamentos" => "Regulamentos",
    "pessoal" => "Concursos e pessoal",
    "outro" => "Outros avisos"
  }

  @rank %{"alta" => 0, "media" => 1, "baixa" => 2}

  @doc """
  `rows` is `[{item, summary}]`. Returns `%{sections: [...], item_ids: [...],
  omitted_item_ids: [...]}` where each section is
  `%{"title" => _, "entries" => [%{"headline" => _, "text" => _, "item_ids" => [_]}]}`.
  """
  def build(rows) do
    {keep, dropped} = Enum.split_with(rows, fn {_i, s} -> s.relevance != "baixa" end)

    clusters =
      keep
      |> Enum.sort_by(fn {i, s} -> {Map.fetch!(@rank, s.relevance), i.id} end)
      |> cluster()

    sections =
      clusters
      |> Enum.group_by(fn c -> section_title(c.lead_summary.category) end)
      |> Enum.map(fn {title, cs} -> {title, cs} end)
      |> Enum.sort_by(fn {_t, cs} ->
        {cs |> Enum.map(&Map.fetch!(@rank, &1.lead_summary.relevance)) |> Enum.min(), -length(cs)}
      end)
      |> Enum.map(fn {title, cs} -> %{"title" => title, "entries" => entries(cs)} end)

    used = sections |> Enum.flat_map(& &1["entries"]) |> Enum.flat_map(& &1["item_ids"])

    %{
      sections: sections,
      item_ids: used,
      omitted_item_ids: Enum.map(dropped, fn {i, _} -> i.id end)
    }
  end

  defp section_title(category), do: Map.get(@section_titles, category, "Outros avisos")

  # Greedy clustering in priority order: an item joins the first cluster whose
  # lead headline it resembles, else it starts one.
  defp cluster(rows) do
    rows
    |> Enum.reduce([], fn {item, summary}, clusters ->
      words = words(summary.headline || item.title)

      case Enum.find_index(clusters, &(jaccard(&1.words, words) >= @similarity)) do
        nil ->
          clusters ++ [%{lead: item, lead_summary: summary, words: words, ids: [item.id]}]

        idx ->
          List.update_at(clusters, idx, &%{&1 | ids: &1.ids ++ [item.id]})
      end
    end)
  end

  defp entries(clusters) do
    {shown, rest} = Enum.split(clusters, @max_entries)

    shown_entries =
      Enum.map(shown, fn c ->
        extra = length(c.ids) - 1

        %{
          "headline" => c.lead_summary.headline,
          "text" =>
            c.lead_summary.summary <>
              if(extra > 0,
                do: " (E mais #{extra} aviso#{plural(extra)} semelhante#{plural(extra)}.)",
                else: ""
              ),
          "item_ids" => c.ids
        }
      end)

    case rest do
      [] ->
        shown_entries

      _ ->
        n = length(rest)

        shown_entries ++
          [
            %{
              "headline" => "Mais #{n} documento#{plural(n)}",
              "text" => rest |> Enum.map(& &1.lead_summary.headline) |> Enum.join("; "),
              "item_ids" => Enum.flat_map(rest, & &1.ids)
            }
          ]
    end
  end

  defp plural(1), do: ""
  defp plural(_), do: "s"

  defp words(text) do
    (text || "")
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
    |> String.split(~r/[^a-z0-9]+/, trim: true)
    |> Enum.filter(&(String.length(&1) > 3))
    |> MapSet.new()
  end

  defp jaccard(a, b) do
    union = MapSet.union(a, b) |> MapSet.size()
    if union == 0, do: 0.0, else: MapSet.size(MapSet.intersection(a, b)) / union
  end
end
