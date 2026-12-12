defmodule Arcada.Summarizer.SummarizeWorker do
  @moduledoc """
  Async write path for summaries. Loads the act and runs either the active
  provider (auto) or a pinned provider+model (manual run, via job args), then
  persists the summary. A `{:async, _}` result is a no-op success. Re-running
  just inserts another summary, which the UI treats as a regeneration.

  Each job is gated by its provider's `max_concurrency` (`Summarizer.Concurrency`)
  before running, so the shared queue honours per-provider limits (issue #22).
  """
  use Oban.Worker, queue: :summarize, max_attempts: 3

  # A down ranker (embeddings server) is a dependency outage, not a job failure:
  # snooze with exponential backoff (1m, 2m, ... capped at 30m) instead of
  # burning attempts. Oban bumps `max_attempts` on every snooze, so the ranker
  # snoozes are counted in `meta` and capped; past the cap the job is cancelled
  # (the sweeper retries the act after its failure cooldown).
  @ranker_snooze_base 60
  @ranker_snooze_max 1_800
  @ranker_max_snoozes 12

  alias Arcada.{Admin, Providers, Repo}
  alias Arcada.Providers.Provider
  alias Arcada.Register.Act
  alias Arcada.Summarizer
  alias Arcada.Summarizer.Concurrency

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"act_id" => act_id} = args} = job) do
    case Repo.get(Act, act_id) do
      nil ->
        # Act was deleted before the job ran — nothing to do, don't retry.
        :ok

      %Act{} = act ->
        case gate(job, args) do
          :ok -> act |> run(args) |> handle(job)
          {:snooze, _} = snooze -> snooze
        end
    end
  end

  # Throttle per the provider this job will actually use. With no resolvable
  # provider (auto run + no active provider, or a pinned id that's gone) there's
  # nothing to gate — `run/2` handles those as a no-op / error.
  defp gate(job, args) do
    case effective_provider(args) do
      %Provider{} = provider -> Concurrency.check(job, provider)
      nil -> :ok
    end
  end

  defp effective_provider(%{"provider_id" => pid}) when not is_nil(pid),
    do: Providers.get_provider(pid)

  defp effective_provider(_args), do: Admin.active_provider()

  # A manual run pins a provider (+ optional model); otherwise use the active one.
  defp run(act, %{"provider_id" => pid} = args) when not is_nil(pid) do
    case Providers.get_provider(pid) do
      nil ->
        {:error, :provider_not_found}

      provider ->
        Summarizer.summarize(act, provider, args["model"], text_strategy: args["text_strategy"])
    end
  end

  defp run(act, _args), do: Summarizer.summarize(act)

  defp handle({:ok, _summary}, _job), do: :ok
  defp handle({:async, _ref}, _job), do: :ok
  # Retrying can't help until a re-ingest fills the act's text.
  defp handle({:error, :no_full_text}, _job), do: {:cancel, :no_full_text}

  defp handle({:error, :ranker_unavailable}, job) do
    n = (job.meta["ranker_snoozes"] || 0) + 1

    if n > @ranker_max_snoozes do
      {:cancel, :ranker_unavailable}
    else
      count_snooze(job, n)
      {:snooze, min(@ranker_snooze_base * Integer.pow(2, n - 1), @ranker_snooze_max)}
    end
  end

  defp handle({:error, reason}, _job), do: {:error, reason}

  # Inline test jobs have no row to update.
  defp count_snooze(%Oban.Job{id: nil}, _n), do: :ok

  defp count_snooze(job, n) do
    Oban.update_job(job, %{meta: Map.put(job.meta, "ranker_snoozes", n)})
  end
end
