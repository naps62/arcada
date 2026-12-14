defmodule Mix.Tasks.Braga.Status do
  @shortdoc "Show what the Braga dataset holds"
  @moduledoc "Per-source item counts, date range, PDF/text coverage, and the last run of each fetch."
  use Mix.Task

  alias Arcada.Municipalities.Braga

  @impl Mix.Task
  def run(_argv) do
    Mix.Task.run("app.start")

    for s <- Braga.stats() do
      Mix.shell().info(
        "#{String.pad_trailing(s.source, 22)} items=#{s.items} #{s.oldest}..#{s.newest} " <>
          "pdf=#{s.with_pdf} text=#{s.with_text}"
      )
    end

    Mix.shell().info("")

    for r <- Braga.runs() do
      err = if r.last_error, do: "  ERROR #{r.last_error}", else: ""

      Mix.shell().info(
        "run #{String.pad_trailing(r.source, 14)} last=#{r.last_run_at} ok=#{r.last_success_at || "never"} " <>
          "fetched=#{r.fetched} new=#{r.inserted}#{err}"
      )
    end
  end
end
