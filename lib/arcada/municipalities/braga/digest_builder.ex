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

  # Headline word overlap needed to merge two items when they carry no reference
  # numbers, and when they do (the numbers must then also match exactly).
  @similarity_no_refs 0.75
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

  @urbanism ~r/loteament|licen[cç]a|edifica|urbaniza|alvar[aá]|discuss[aã]o p[uú]blica|obras?\b|empreitada|constru[cç]|\bplano\b|\bPDM\b|arruamento|requalifica/iu

  # Individual notices never worth a line in the daily post, whatever relevance
  # the model gave them (vehicle abandonment and similar personal notifications).
  @routine ~r/abandono (de )?ve[ií]culo|ve[ií]culo.{0,20}abandonado|notifica[cç][aã]o.{0,30}(propriet[aá]rio|interessado)/iu

  defp keep?(item, summary) do
    summary.relevance != "baixa" and
      not (Enum.join([summary.headline, item.title], " ") =~ @routine)
  end

  @doc """
  `rows` is `[{item, summary}]`. Returns `%{sections: [...], item_ids: [...],
  omitted_item_ids: [...]}` where each section is
  `%{"title" => _, "entries" => [%{"headline" => _, "text" => _, "item_ids" => [_]}]}`.
  """
  def build(rows) do
    {keep, dropped} = Enum.split_with(rows, fn {i, s} -> keep?(i, s) end)

    clusters =
      keep
      |> Enum.sort_by(fn {i, s} -> {Map.fetch!(@rank, s.relevance), i.id} end)
      |> cluster()
      |> disambiguate()

    sections =
      clusters
      |> Enum.group_by(&section_title/1)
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

  # The model's category wins unless it said "outro"; then obvious keywords in the
  # text decide, since a small model often parks loteamentos and traffic notices there.
  defp section_title(%{lead_summary: %{category: cat}} = c) when cat in ["urbanismo", "obras"] do
    # A small model over-files things under urbanismo (e.g. a visit programme):
    # require an urbanism word somewhere in the text.
    if identity_text(c) =~ @urbanism, do: "Urbanismo e obras", else: "Outros avisos"
  end

  defp section_title(%{lead_summary: %{category: cat}}) when cat not in [nil, "outro"],
    do: Map.get(@section_titles, cat, "Outros avisos")

  defp section_title(c), do: keyword_section(identity_text(c)) || "Outros avisos"

  defp keyword_section(text) do
    cond do
      text =~ @urbanism ->
        "Urbanismo e obras"

      text =~ ~r/tr[aâ]nsito|circula[cç][aã]o|estacionamento|via p[uú]blica/iu ->
        "Trânsito e mobilidade"

      text =~ ~r/concurso|procedimento concursal|recrutamento/iu ->
        "Concursos e pessoal"

      true ->
        nil
    end
  end

  defp identity_text(%{lead: item, lead_summary: s}),
    do: Enum.join([s.headline, item.title, item.summary], " ")

  # Greedy clustering in priority order: an item joins the first cluster whose
  # lead headline it resembles, else it starts one.
  defp cluster(rows) do
    rows
    |> Enum.reduce([], fn {item, summary}, clusters ->
      words = words(summary.headline || item.title)
      refs = refs(item)

      case Enum.find_index(clusters, &same?(&1, words, refs)) do
        nil ->
          clusters ++
            [%{lead: item, lead_summary: summary, words: words, refs: refs, ids: [item.id]}]

        idx ->
          List.update_at(clusters, idx, &%{&1 | ids: &1.ids ++ [item.id]})
      end
    end)
  end

  # Two items are the same story only when their headlines overlap AND they cite
  # the same reference numbers (process, alvará…). A run of "alteração de
  # loteamento" notices for different alvarás shares most words but not numbers.
  defp same?(cluster, words, refs) do
    score = jaccard(cluster.words, words)

    cond do
      cluster.refs != refs -> false
      MapSet.size(refs) == 0 -> score >= @similarity_no_refs
      true -> score >= @similarity
    end
  end

  # Reference numbers like "30853/2025" or "64/1990" in the document's own text:
  # the title for Câmara items, the DRE sumário for Série II acts.
  defp refs(item) do
    text = if item.source == "dre2", do: item.summary, else: item.title

    # Process-like numbers (30853/2025) and licence plates (53-51-PM).
    ~r/\d+\/\d{2,4}|\b[0-9A-Z]{2}-[0-9A-Z]{2}-[0-9A-Z]{2}\b/
    |> Regex.scan(text || "")
    |> Enum.map(&hd/1)
    |> MapSet.new()
  end

  # Generic headlines ("Discussão pública sobre alteração de licença…") repeat
  # across separate stories: when two clusters share a headline, append their
  # reference numbers so the entries can be told apart.
  defp disambiguate(clusters) do
    dup =
      clusters
      |> Enum.frequencies_by(& &1.lead_summary.headline)
      |> Enum.filter(&(elem(&1, 1) > 1))
      |> Map.new()

    Enum.map(clusters, fn c ->
      h = c.lead_summary.headline

      if Map.has_key?(dup, h) and MapSet.size(c.refs) > 0 and not String.contains?(h, "n.º") do
        tag = c.refs |> Enum.sort() |> Enum.take(2) |> Enum.join(", ")
        put_in(c, [:lead_summary], %{c.lead_summary | headline: "#{h} (n.º #{tag})"})
      else
        c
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
