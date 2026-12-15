defmodule Arcada.Municipalities.Braga do
  @moduledoc """
  The Braga municipality dataset: documents and posts collected from the
  Câmara, the Assembleia Municipal and Diário da República Série II.

  Deliberately separate from the DRE register (`Arcada.Register`). Nothing here
  is rendered on a public page; it is collected for later summarization and a
  municipality page.

  `ingest/2` is idempotent: it upserts on `{source, external_id}` and refreshes
  the source-derived fields, leaving fetched text untouched.
  """

  import Ecto.Query

  alias Arcada.Repo
  alias Arcada.Municipalities.Braga.{IngestWorker, Item, Sources, SourceRun, TextWorker}

  require Logger

  @doc "Whether scheduled ingestion is switched on (`BRAGA_INGEST=true` in prod)."
  def ingest_enabled?, do: Application.get_env(:arcada, :braga_ingest, false)

  defp sources_mod, do: Application.get_env(:arcada, :braga_sources, Sources)

  @doc """
  Fetch one source and upsert its items. Returns
  `{:ok, %{fetched: n, inserted: m}}` or `{:error, reason}`. Records a run row
  either way.
  """
  def ingest(source, opts \\ []) do
    result =
      with {:ok, raw} <- sources_mod().fetch(source, opts) do
        attrs = raw |> Enum.map(&normalize/1) |> Enum.uniq_by(&{&1.source, &1.external_id})
        {:ok, upsert_items(attrs)}
      end

    record_run(source, result)
    result
  end

  # Page caps for a full-history load (DRE pages hold 25 acts, listings 20).
  @backfill_pages %{
    "dre2" => 120,
    "am" => 8,
    "atas" => 15,
    "editais" => 80,
    "regulamentos" => 8,
    "news" => 1,
    "agenda" => 1,
    "codigo" => 1
  }

  @doc """
  Enqueue a one-off history load: one ingest job per source (page caps above),
  plus a self-rescheduling text chain. Safe to repeat — ingest is idempotent.
  Jobs run on the single-slot `:municipalities` queue, so sources load one at a
  time. Works whether or not `BRAGA_INGEST` is set. Returns the inserted jobs.

      bin/arcada rpc 'Arcada.Municipalities.Braga.backfill()'
  """
  def backfill(pages \\ @backfill_pages) do
    ingest_jobs =
      for {source, n} <- pages do
        %{source: source, max_pages: n, backfill: true}
        |> IngestWorker.new()
        |> Oban.insert!()
      end

    text_job = %{backfill: true, limit: 25} |> TextWorker.new(schedule_in: 60) |> Oban.insert!()
    ingest_jobs ++ [text_job]
  end

  @doc "Upsert normalized item attrs. Returns `%{fetched: n, inserted: m}`."
  def upsert_items([]), do: %{fetched: 0, inserted: 0}

  def upsert_items(attrs) when is_list(attrs) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    sources = attrs |> Enum.map(& &1.source) |> Enum.uniq()
    ids = Enum.map(attrs, & &1.external_id)

    existing =
      from(i in Item, where: i.source in ^sources and i.external_id in ^ids, select: i.id)
      |> Repo.aggregate(:count)

    rows =
      Enum.map(attrs, fn a ->
        a
        |> Map.take(~w(source external_id kind number title summary published_at
                       source_url pdf_url metadata content_hash)a)
        |> Map.put_new(:metadata, %{})
        |> Map.merge(%{inserted_at: now, updated_at: now})
      end)

    # Postgres caps a statement at 65535 parameters; stay well under it.
    rows
    |> Enum.chunk_every(500)
    |> Enum.each(fn chunk ->
      Repo.insert_all(Item, chunk,
        on_conflict: {:replace, Item.refreshable_fields() ++ [:updated_at]},
        conflict_target: [:source, :external_id]
      )
    end)

    %{fetched: length(attrs), inserted: length(attrs) - existing}
  end

  @doc "Turn a source's loose item map into `Item` attributes."
  def normalize(%{} = raw) do
    {known, extra} =
      Map.split(raw, ~w(source external_id kind number title summary published_at url pdf_url)a)

    attrs = %{
      source: known.source,
      external_id: to_string(known.external_id),
      kind: known[:kind],
      number: known[:number],
      title: known[:title],
      summary: known[:summary],
      published_at: parse_date(known[:published_at]),
      source_url: known[:url],
      pdf_url: known[:pdf_url],
      metadata: extra |> Enum.reject(fn {_, v} -> is_nil(v) end) |> Map.new()
    }

    Map.put(attrs, :content_hash, hash(attrs))
  end

  defp hash(a) do
    [a.title, a.summary, a.published_at, a.pdf_url, a.source_url, a.metadata[:in_force]]
    |> Enum.map_join("\u0000", &to_string/1)
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp parse_date(%Date{} = d), do: d

  defp parse_date(<<_::binary-size(10)>> = s) do
    case Date.from_iso8601(s) do
      {:ok, d} -> d
      _ -> nil
    end
  end

  defp parse_date(_), do: nil

  defp record_run(source, result) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    base = %{source: source, last_run_at: now, inserted_at: now, updated_at: now}

    {attrs, replace} =
      case result do
        {:ok, %{fetched: f, inserted: i}} ->
          {Map.merge(base, %{last_success_at: now, last_error: nil, fetched: f, inserted: i}),
           [:last_run_at, :last_success_at, :last_error, :fetched, :inserted, :updated_at]}

        {:error, reason} ->
          {Map.put(base, :last_error, inspect(reason) |> String.slice(0, 500)),
           [:last_run_at, :last_error, :updated_at]}
      end

    Repo.insert_all(SourceRun, [attrs],
      on_conflict: {:replace, replace},
      conflict_target: [:source]
    )
  end

  # --- reading -------------------------------------------------------------

  @doc """
  Items, newest first. Options: `:source`, `:kind`, `:q` (case-insensitive match
  on title/number/summary), `:limit` (default 50).
  """
  def list_items(opts \\ []) do
    Item
    |> maybe_where(:source, opts[:source])
    |> maybe_where(:kind, opts[:kind])
    |> maybe_search(opts[:q])
    |> order_by([i], desc_nulls_last: i.published_at, desc: i.id)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> Repo.all()
  end

  defp maybe_search(query, q) when q in [nil, ""], do: query

  defp maybe_search(query, q) do
    pattern = "%" <> String.replace(q, ~r/[\\%_]/, "\\\\\\0") <> "%"

    where(
      query,
      [i],
      ilike(i.title, ^pattern) or ilike(i.number, ^pattern) or ilike(i.summary, ^pattern)
    )
  end

  @doc "One item by id, or nil."
  def get_item(id), do: Repo.get(Item, id)

  @doc "Distinct kinds, optionally within one source."
  def kinds(source \\ nil) do
    Item
    |> maybe_where(:source, source)
    |> where([i], not is_nil(i.kind))
    |> distinct(true)
    |> select([i], i.kind)
    |> order_by([i], i.kind)
    |> Repo.all()
  end

  defp maybe_where(q, _field, nil), do: q
  defp maybe_where(q, field, value), do: where(q, [i], field(i, ^field) == ^value)

  @doc "Per-source item counts, date range and text coverage."
  def stats do
    from(i in Item,
      group_by: i.source,
      order_by: i.source,
      select: %{
        source: i.source,
        items: count(i.id),
        oldest: min(i.published_at),
        newest: max(i.published_at),
        with_pdf: count(i.pdf_url),
        with_text: count(i.raw_text)
      }
    )
    |> Repo.all()
  end

  @doc "Last-run rows, one per fetched source name."
  def runs, do: Repo.all(from r in SourceRun, order_by: r.source)
end
