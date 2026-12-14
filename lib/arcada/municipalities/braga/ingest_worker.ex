defmodule Arcada.Municipalities.Braga.IngestWorker do
  @moduledoc """
  Oban worker: fetch one Braga source and upsert its items.

  Args: `%{"source" => "editais"}`, optionally `"max_pages" => n`. A no-op unless
  `Arcada.Municipalities.Braga.ingest_enabled?/0` (cron entries exist in every
  env, `BRAGA_INGEST=true` switches them on in prod) or the job carries
  `"backfill" => true`, which `Braga.backfill/0` sets so a one-off history load
  works without turning scheduled ingestion on.
  """
  use Oban.Worker, queue: :municipalities, max_attempts: 3

  require Logger

  alias Arcada.Municipalities.Braga

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"source" => source} = args}) do
    if Braga.ingest_enabled?() or args["backfill"] == true do
      opts = if n = args["max_pages"], do: [max_pages: n], else: []

      case Braga.ingest(source, opts) do
        {:ok, stats} ->
          Logger.info("braga ingest #{source}: #{inspect(stats)}")
          :ok

        {:error, reason} ->
          {:error, reason}
      end
    else
      :ok
    end
  end
end
