defmodule Mix.Tasks.Braga.Ingest do
  @shortdoc "Ingest Braga municipality sources into municipalities_braga_items"
  @moduledoc """
  Fetch Braga sources and upsert them into the database (works regardless of
  `BRAGA_INGEST`, which only gates the scheduled workers).

      mix braga.ingest                       # every source, recent items
      mix braga.ingest editais atas          # only these sources
      mix braga.ingest dre2 --backfill       # walk all pages (slow, polite)
      mix braga.ingest --pages 10            # explicit page cap
      mix braga.ingest --text 50             # then fetch PDF text for 50 items

  Sources: dre2 news agenda am atas editais regulamentos codigo.
  """
  use Mix.Task

  alias Arcada.Municipalities.Braga
  alias Arcada.Municipalities.Braga.{Sources, TextWorker}

  @backfill_pages 400

  @impl Mix.Task
  def run(argv) do
    {opts, names, _} =
      OptionParser.parse(argv, strict: [backfill: :boolean, pages: :integer, text: :integer])

    Mix.Task.run("app.start")

    names = if names == [], do: Sources.names(), else: names

    fetch_opts =
      cond do
        opts[:pages] -> [max_pages: opts[:pages]]
        opts[:backfill] -> [max_pages: @backfill_pages]
        true -> []
      end

    for name <- names do
      case Braga.ingest(name, fetch_opts) do
        {:ok, %{fetched: f, inserted: i}} -> Mix.shell().info("#{name}: fetched #{f}, new #{i}")
        {:error, reason} -> Mix.shell().error("#{name}: #{inspect(reason)}")
      end
    end

    if n = opts[:text] do
      Mix.shell().info("fetching text for up to #{n} items…")
      TextWorker.run(n)
    end

    Mix.Tasks.Braga.Status.run([])
  end
end
