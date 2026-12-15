defmodule Mix.Tasks.Braga.Digest do
  @shortdoc "Summarize Braga items and build the daily digest (uses the active LLM provider)"
  @moduledoc """
  Run the Braga summary + digest pipeline synchronously for a date and print
  the result.

      mix braga.digest                 # today
      mix braga.digest 2026-12-11
      mix braga.digest --days 7        # each of the last 7 days
  """
  use Mix.Task

  alias Arcada.Municipalities.Braga.Pipeline

  @impl Mix.Task
  def run(argv) do
    {opts, args, _} = OptionParser.parse(argv, strict: [days: :integer])
    Mix.Task.run("app.start")

    dates =
      case {args, opts[:days]} do
        {[d], _} -> [Date.from_iso8601!(d)]
        {_, n} when is_integer(n) -> for k <- (n - 1)..0//-1, do: Date.add(Date.utc_today(), -k)
        _ -> [Date.utc_today()]
      end

    for date <- dates do
      case Pipeline.run(date) do
        {:ok, %{status: "empty"}} ->
          Mix.shell().info("#{date}: nothing to post")

        {:ok, d} ->
          Mix.shell().info("#{date}: #{d.title}")
          if d.intro, do: Mix.shell().info(d.intro)

          for s <- d.sections do
            Mix.shell().info("\n## #{s["title"]}")

            for e <- s["entries"],
                do: Mix.shell().info("- #{e["text"]}  [#{Enum.join(e["item_ids"], ",")}]")
          end

        {:error, reason} ->
          Mix.shell().error("#{date}: #{inspect(reason)}")
      end
    end
  end
end
