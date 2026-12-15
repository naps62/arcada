defmodule Arcada.Municipalities.Braga.Pipeline do
  @moduledoc """
  Braga summarization pipeline: per-item summaries (`summarize_item/1`) feed one
  daily digest (`build_digest/2`) that drops duplicates and irrelevant items.

  Eligible items are the Câmara editais and regulamentos with extracted text,
  Câmara ordens de trabalho, DRE Série II acts (their sumário) and the news RSS.
  Atas, Assembleia Municipal posts and the Código Regulamentar are not summarized
  yet. Nothing here is shown publicly.
  """

  import Ecto.Query
  require Logger

  alias Arcada.Repo
  alias Arcada.Municipalities.Braga.{Digest, DigestBuilder, Item, LLM, Prompts, Summary}

  @text_chars 12_000

  @doc "Items that can be summarized and have no summary yet (newest first)."
  def pending_items(limit, opts \\ []) do
    from(i in eligible(),
      left_join: s in Summary,
      on: s.item_id == i.id,
      where: is_nil(s.id),
      order_by: [desc: i.published_at, desc: i.id],
      limit: ^limit
    )
    |> maybe_date(opts[:date])
    |> Repo.all()
  end

  def pending_count(date) do
    from(i in eligible(),
      left_join: s in Summary,
      on: s.item_id == i.id,
      where: is_nil(s.id) and i.published_at == ^date
    )
    |> Repo.aggregate(:count)
  end

  defp maybe_date(q, nil), do: q
  defp maybe_date(q, date), do: where(q, [i], i.published_at == ^date)

  defp eligible do
    from(i in Item,
      where: not is_nil(i.published_at),
      where:
        (i.source in ["camara_editais", "camara_regulamentos"] and not is_nil(i.raw_text)) or
          (i.source == "camara_atas" and i.kind == "ordem_de_trabalhos" and
             not is_nil(i.raw_text)) or
          (i.source in ["dre2", "news_rss_1"] and not is_nil(i.summary))
    )
  end

  @doc "Text fed to the model for an item."
  def input_text(%Item{raw_text: text}) when is_binary(text) and text != "" do
    text
    |> String.replace(~r/[ \t]+/, " ")
    |> String.replace(~r/\n{3,}/, "\n\n")
    |> String.slice(0, @text_chars)
  end

  def input_text(%Item{summary: summary}), do: summary || ""

  @doc "Summarize one item and store (or replace) its summary."
  def summarize_item(%Item{} = item) do
    user = Prompts.item_user(item, input_text(item))

    with {:ok, obj, usage} <- LLM.complete(Prompts.item_system(), user, Prompts.item_schema()),
         {:ok, attrs} <- item_attrs(obj) do
      attrs =
        Map.merge(attrs, %{
          item_id: item.id,
          model: usage[:model],
          prompt_version: Prompts.version(),
          input_tokens: usage[:input_tokens],
          output_tokens: usage[:output_tokens],
          cost_usd: usage[:cost_usd],
          generated_at: now()
        })

      %Summary{}
      |> Summary.changeset(attrs)
      |> Repo.insert(
        on_conflict: {:replace_all_except, [:id, :item_id, :inserted_at]},
        conflict_target: [:item_id]
      )
    end
  end

  defp item_attrs(%{"summary" => s, "relevance" => r} = obj)
       when is_binary(s) and s != "" and r in ~w(alta media baixa) do
    {:ok,
     %{
       headline: obj["headline"],
       summary: s,
       relevance: r,
       category: if(obj["category"] in Prompts.categories(), do: obj["category"], else: "outro"),
       key_date: blank_to_nil(obj["key_date"]),
       routine: obj["routine"] == true
     }}
  end

  defp item_attrs(_), do: {:error, :unparseable_summary}

  @doc """
  Build and store the digest for publication `date` from the summaries that
  exist. The layout (dedupe, grouping, ordering) is deterministic
  (`DigestBuilder`); the model only writes the title, and a failure
  there falls back to a plain title instead of failing the day.

  Returns `{:ok, %Digest{}}` (status `"ready"` or `"empty"`). Replaces any
  existing digest for the date.
  """
  def build_digest(%Date{} = date, _opts \\ []) do
    layout = date |> digest_rows() |> DigestBuilder.build()

    if layout.sections == [] do
      store_digest(date, %{status: "empty", omitted_item_ids: layout.omitted_item_ids})
    else
      {title, usage} = headline(date, layout.sections)

      store_digest(
        date,
        meta(usage, %{
          status: "ready",
          title: title,
          sections: layout.sections,
          item_ids: layout.item_ids,
          omitted_item_ids: layout.omitted_item_ids
        })
      )
    end
  end

  # Title from the model, retried once on a bad reply and clamped to one short line.
  defp headline(date, sections) do
    user = Prompts.headline_user(date, sections)

    result =
      Enum.find_value(1..2, fn _ ->
        case LLM.complete(Prompts.headline_system(), user, Prompts.headline_schema(),
               max_tokens: 300,
               text_field: "title"
             ) do
          {:ok, %{"title" => t}, usage} when is_binary(t) and t != "" ->
            {clamp_title(t), usage}

          other ->
            Logger.warning(
              "braga digest #{date}: headline attempt failed: #{inspect(other) |> String.slice(0, 200)}"
            )

            nil
        end
      end)

    result || {"Braga: #{Calendar.strftime(date, "%d/%m/%Y")}", %{}}
  end

  # A small model sometimes joins several topics with ";" or runs on: keep the
  # first topic, at most @title_chars characters, cut at a word boundary.
  @title_chars 90
  # A long title with a comma is "A, B e C" (several topics joined): keep the first.
  defp first_of_list(title) do
    if String.length(title) > 50 and String.contains?(title, ","),
      do: title |> String.split(",", parts: 2) |> hd(),
      else: title
  end

  defp clamp_title(title) do
    first =
      title
      |> String.split(";", parts: 2)
      |> hd()
      |> first_of_list()
      |> String.trim()
      |> String.trim_trailing(".")

    if String.length(first) <= @title_chars do
      first
    else
      cut = String.slice(first, 0, @title_chars)
      (cut |> String.split(" ") |> Enum.drop(-1) |> Enum.join(" ")) <> "…"
    end
  end

  # Summaries for the date; when there are very many, drop the low-relevance
  # ones first so the layout stays bounded.
  defp digest_rows(date) do
    from(i in Item,
      join: s in Summary,
      on: s.item_id == i.id,
      where: i.published_at == ^date,
      order_by: [
        asc: fragment("case ? when 'alta' then 0 when 'media' then 1 else 2 end", s.relevance),
        asc: i.id
      ],
      select: {i, s}
    )
    |> Repo.all()
  end

  defp meta(usage, attrs) do
    Map.merge(attrs, %{
      model: usage[:model],
      prompt_version: Prompts.version(),
      input_tokens: usage[:input_tokens],
      output_tokens: usage[:output_tokens],
      cost_usd: usage[:cost_usd]
    })
  end

  defp store_digest(date, attrs) do
    attrs = Map.merge(%{date: date, generated_at: now()}, attrs)

    %Digest{}
    |> Digest.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :date, :inserted_at]},
      conflict_target: [:date]
    )
  end

  defp blank_to_nil(s) when s in [nil, ""], do: nil
  defp blank_to_nil(s), do: s

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  # --- reading ---------------------------------------------------------------

  @doc """
  Enqueue digest jobs for every publication date with items in the last `days`
  days (default 14), oldest first. Each job summarizes its date's items and then
  builds the digest; works without `BRAGA_DIGEST`. Returns the dates.

      bin/arcada rpc 'Arcada.Municipalities.Braga.Pipeline.backfill(14) |> IO.inspect()'
  """
  def backfill(days \\ 14) do
    since = Date.add(Date.utc_today(), -days)

    dates =
      from(i in eligible(),
        where: i.published_at >= ^since,
        distinct: true,
        order_by: i.published_at,
        select: i.published_at
      )
      |> Repo.all()

    for d <- dates do
      %{date: Date.to_iso8601(d), backfill: true}
      |> Arcada.Municipalities.Braga.DigestWorker.new()
      |> Oban.insert!()
    end

    dates
  end

  @doc "Digests newest first."
  def list_digests(limit \\ 30) do
    from(d in Digest, order_by: [desc: d.date], limit: ^limit) |> Repo.all()
  end

  @doc "Items by id, as a map."
  def items_by_id(ids) do
    from(i in Item, where: i.id in ^ids) |> Repo.all() |> Map.new(&{&1.id, &1})
  end

  @doc "Summary for an item, or nil."
  def get_summary(item_id), do: Repo.get_by(Summary, item_id: item_id)

  @doc """
  Run the whole pipeline for a date synchronously: summarize every pending item
  of that date (stopping at the first LLM error), then build the digest.
  """
  def run(%Date{} = date) do
    with :ok <- summarize_pending(date) do
      build_digest(date)
    end
  end

  defp summarize_pending(date) do
    case pending_items(500, date: date) do
      [] ->
        :ok

      items ->
        Enum.reduce_while(items, :ok, fn item, :ok ->
          case summarize_item(item) do
            {:ok, _} -> {:cont, :ok}
            {:error, reason} -> {:halt, {:error, {item.id, reason}}}
          end
        end)
    end
  end
end
