defmodule Arcada.Municipalities.Braga.DigestWorker do
  @moduledoc """
  Oban worker: produce the Braga daily digest for one publication date.

  Args: `%{"date" => "YYYY-MM-DD"}` (default today, UTC), optionally
  `"backfill" => true`. Scheduled runs are no-ops unless `BRAGA_DIGEST=true`
  (the pipeline spends LLM calls); backfill jobs run regardless.

  Steps: enqueue summaries for the date's items that lack one and snooze until
  they are done (bounded), then build the digest from the summaries.
  """
  use Oban.Worker, queue: :braga_llm, max_attempts: 5

  require Logger

  alias Arcada.Municipalities.Braga.{Pipeline, SummarizeWorker}

  # After this many attempts (snoozes count) build the digest with what exists.
  @max_waits 40

  @impl Oban.Worker
  def perform(%Oban.Job{args: args, attempt: attempt}) do
    if enabled?() or args["backfill"] == true do
      date = parse(args["date"])

      case Pipeline.pending_items(500, date: date) do
        [] ->
          build(date)

        pending when attempt < @max_waits ->
          Enum.each(pending, &(%{item_id: &1.id} |> SummarizeWorker.new() |> Oban.insert()))
          {:snooze, 120}

        _pending ->
          Logger.warning("braga digest #{date}: building with unsummarized items left")
          build(date)
      end
    else
      :ok
    end
  end

  defp build(date) do
    case Pipeline.build_digest(date) do
      {:ok, digest} ->
        Logger.info("braga digest #{date}: #{digest.status}")
        :ok

      {:error, :no_active_provider} ->
        {:snooze, 600}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp parse(nil), do: Date.utc_today()
  defp parse(iso), do: Date.from_iso8601!(iso)

  def enabled?, do: Application.get_env(:arcada, :braga_digest, false)
end
