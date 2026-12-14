defmodule Arcada.Municipalities.Braga.TextWorker do
  @moduledoc """
  Oban worker: download the PDFs of a batch of Braga items that still lack text
  and store the `pdftotext` output.

  Only Câmara document sources and the Código Regulamentar are fetched (the
  legacy site hosts the files there); DRE and WordPress items carry their text
  elsewhere. Most atas are ZIPs of PDFs, handled by `PdfText`; documents with
  no extractable text (scanned) are labelled `empty`. Failures are recorded in
  `text_status` and retried at most `@max_attempts` times, so a 100 MB zip posing
  as a PDF is tried, labelled `too_large`, and left alone.

  Args: `%{"limit" => 20}` (default 20). No-op unless ingestion is enabled or the
  job carries `"backfill" => true`; a backfill job schedules its own successor
  until nothing is pending, so a full history drains in one chain.
  """
  use Oban.Worker, queue: :municipalities, max_attempts: 1

  import Ecto.Query
  require Logger

  alias Arcada.Repo
  alias Arcada.Municipalities.Braga
  alias Arcada.Municipalities.Braga.Item

  @text_sources ~w(camara_atas camara_editais camara_regulamentos codigo_regulamentar)
  @max_attempts 3

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    backfill? = args["backfill"] == true

    if Braga.ingest_enabled?() or backfill? do
      run(Map.get(args, "limit", 20))
      # Without pdftotext rows never leave `pending`; don't chain forever.
      if (backfill? and System.find_executable("pdftotext")) && pending(1) != [],
        do: args |> new(schedule_in: 5) |> Oban.insert()

      :ok
    else
      :ok
    end
  end

  @doc "Fetch text for up to `limit` pending items. Returns the number processed."
  def run(limit \\ 20) do
    pending(limit) |> Enum.each(&fetch_one/1)
    :ok
  end

  def pending(limit) do
    from(i in Item,
      where:
        i.source in ^@text_sources and not is_nil(i.pdf_url) and is_nil(i.raw_text) and
          i.text_attempts < ^@max_attempts and
          (is_nil(i.text_status) or i.text_status in ["error", "http_error"]),
      order_by: [desc_nulls_last: i.published_at, desc: i.id],
      limit: ^limit
    )
    |> Repo.all()
  end

  defp fetch_one(%Item{} = item) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    changes =
      case fetcher().pdf_text(item.pdf_url) do
        {:ok, text} ->
          %{raw_text: text, text_status: "ok", text_fetched_at: now}

        {:error, :too_large} ->
          %{text_status: "too_large", text_attempts: @max_attempts}

        {:error, :not_pdf} ->
          %{text_status: "not_pdf", text_attempts: @max_attempts}

        {:error, :empty} ->
          Logger.warning("braga text #{item.id}: no extractable text (scanned?)")
          %{text_status: "empty", text_attempts: @max_attempts}

        {:error, :no_pdftotext} ->
          Logger.warning("braga text: pdftotext not installed, leaving item #{item.id} pending")
          %{}

        {:error, {:http, _}} ->
          %{text_status: "http_error", text_attempts: item.text_attempts + 1}

        {:error, reason} ->
          Logger.warning("braga text #{item.id}: #{inspect(reason)}")
          %{text_status: "error", text_attempts: item.text_attempts + 1}
      end

    item |> Ecto.Changeset.change(changes) |> Repo.update!()
  end

  defp fetcher,
    do: Application.get_env(:arcada, :braga_text_fetcher, Braga.Sources.Web)
end
