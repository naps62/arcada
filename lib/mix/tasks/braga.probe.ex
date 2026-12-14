defmodule Mix.Tasks.Braga.Probe do
  @shortdoc "PROTOTYPE: fetch Braga municipality sources and report what data we get"
  @moduledoc """
  Local exploration only. Fetches every Braga source, writes the raw normalized
  items to `tmp/braga/<source>.json` and prints, per source: item count, date
  range, field fill rates and a few samples. Nothing touches the database.

      mix braga.probe                  # all sources
      mix braga.probe dre2 news        # only some (dre2 news agenda am atas codigo)
      mix braga.probe --pages 5        # pages for paginated sources
  """
  use Mix.Task

  alias Arcada.Municipalities.Braga.Sources.{Dre2, Web}

  @sources ~w(dre2 news agenda am atas editais regulamentos codigo)

  @impl Mix.Task
  def run(argv) do
    {opts, names, _} = OptionParser.parse(argv, strict: [pages: :integer])
    Mix.Task.run("app.config")
    {:ok, _} = Application.ensure_all_started(:req)

    pages = opts[:pages] || 3
    names = if names == [], do: @sources, else: names
    File.mkdir_p!("tmp/braga")

    for name <- names, name in @sources do
      Mix.shell().info("\n=== #{name} ===")
      report(name, fetch(name, pages))
    end

    if "atas" in names, do: probe_pdfs()
  end

  defp fetch("dre2", pages) do
    case Dre2.fetch(max_pages: pages) do
      {:ok, %{total: total, items: items}} ->
        Mix.shell().info("total hits for emissor: #{total}")
        {:ok, items}

      err ->
        err
    end
  end

  defp fetch("news", _), do: Web.news(1)
  defp fetch("agenda", _), do: Web.news(2)
  defp fetch("am", pages), do: Web.am_posts(pages)
  defp fetch("atas", pages), do: Web.atas(pages)
  defp fetch("editais", pages), do: Web.editais(pages)
  defp fetch("regulamentos", pages), do: Web.regulamentos(pages)
  defp fetch("codigo", _), do: Web.codigo_regulamentar()

  defp report(name, {:ok, items}) do
    File.write!("tmp/braga/#{name}.json", Jason.encode!(items, pretty: true))

    dates = items |> Enum.map(& &1[:published_at]) |> Enum.reject(&is_nil/1) |> Enum.sort()

    Mix.shell().info(
      "items: #{length(items)}  dates: #{List.first(dates)} .. #{List.last(dates)}"
    )

    keys = items |> Enum.flat_map(&Map.keys/1) |> Enum.uniq() |> Enum.sort()

    fill =
      Enum.map_join(keys, ", ", fn k ->
        n = Enum.count(items, &present?(&1[k]))
        "#{k}=#{n}"
      end)

    Mix.shell().info("filled fields: #{fill}")

    kinds =
      items |> Enum.frequencies_by(& &1[:kind]) |> Enum.sort_by(&(-elem(&1, 1))) |> Enum.take(8)

    Mix.shell().info("kinds: #{inspect(kinds)}")

    ids = Enum.map(items, & &1[:external_id])
    Mix.shell().info("unique external_ids: #{length(Enum.uniq(ids))}/#{length(ids)}")

    for i <- Enum.take(items, 3), do: Mix.shell().info("  - " <> sample(i))
  end

  defp report(name, other), do: Mix.shell().error("#{name} FAILED: #{inspect(other)}")

  defp sample(i) do
    "#{i[:published_at]} [#{i[:kind]}] #{i[:title]} (#{i[:external_id]})"
  end

  defp present?(nil), do: false
  defp present?(""), do: false
  defp present?([]), do: false
  defp present?(_), do: true

  # Download a couple of ata PDFs to see whether text extracts.
  defp probe_pdfs do
    with {:ok, items} <- Web.atas(1) do
      docs = items |> Enum.filter(&(&1.kind in ["ata", "ordem_de_trabalhos"])) |> Enum.take(3)
      Mix.shell().info("\n=== PDF probe (first #{length(docs)} docs) ===")

      for d <- docs do
        case Web.probe_pdf(d.pdf_url) do
          {:ok, r} ->
            Mix.shell().info("#{d.title}\n  #{inspect(Map.drop(r, [:text_sample]))}")

            Mix.shell().info(
              "  sample: #{r.text_sample |> String.replace(~r/\s+/, " ") |> String.slice(0, 300)}"
            )

          err ->
            Mix.shell().error("#{d.title}: #{inspect(err)}")
        end
      end
    end
  end
end
