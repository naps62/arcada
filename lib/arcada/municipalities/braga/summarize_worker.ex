defmodule Arcada.Municipalities.Braga.SummarizeWorker do
  @moduledoc """
  Oban worker: summarize one Braga item (`%{"item_id" => id}`). Enqueued by
  `DigestWorker` for the items of the day it is about to digest. Idempotent: an
  item that already has a summary is skipped, and a duplicate pending job for the
  same item is dropped.
  """
  use Oban.Worker,
    queue: :braga_llm,
    max_attempts: 3,
    unique: [period: 3_600, keys: [:item_id], states: :incomplete]

  alias Arcada.Repo
  alias Arcada.Municipalities.Braga.{Item, Pipeline}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"item_id" => id}}) do
    case Repo.get(Item, id) do
      nil ->
        :ok

      item ->
        if Pipeline.get_summary(item.id) do
          :ok
        else
          case Pipeline.summarize_item(item) do
            {:ok, _} -> :ok
            {:error, :no_active_provider} -> {:snooze, 600}
            {:error, reason} -> {:error, reason}
          end
        end
    end
  end
end
