defmodule Arcada.Municipalities.Braga.PipelineTest do
  # async: false — swaps global app env (stub LLM).
  use Arcada.DataCase, async: false
  use Oban.Testing, repo: Arcada.Repo

  alias Arcada.Municipalities.Braga
  alias Arcada.Municipalities.Braga.{Digest, DigestWorker, Pipeline, Summary}
  alias Arcada.Repo

  defmodule StubLLM do
    @moduledoc false
    def complete(_system, user, schema, _opts \\ []) do
      send(self(), {:llm, user})

      cond do
        schema["required"] == ["title", "intro"] ->
          if Process.get(:headline_fails),
            do: {:error, :unparseable_reply},
            else: {:ok, %{"title" => "Dia em Braga", "intro" => ""}, %{model: "stub"}}

        true ->
          title = Regex.run(~r/^Título: (.*)$/m, user) |> List.last()
          rel = if title =~ "rotina", do: "baixa", else: "alta"

          {:ok,
           %{
             "headline" => title,
             "summary" => "Resumo de #{title}.",
             "relevance" => rel,
             "category" => if(title =~ "trânsito", do: "mobilidade", else: "urbanismo"),
             "key_date" => "",
             "routine" => rel == "baixa"
           }, %{model: "stub", input_tokens: 100, output_tokens: 20}}
      end
    end
  end

  setup do
    prev = Application.get_env(:arcada, :braga_llm)
    Application.put_env(:arcada, :braga_llm, StubLLM)

    on_exit(fn ->
      if prev,
        do: Application.put_env(:arcada, :braga_llm, prev),
        else: Application.delete_env(:arcada, :braga_llm)

      Application.delete_env(:arcada, :braga_digest)
    end)

    :ok
  end

  defp item(n, attrs \\ %{}) do
    base = %{
      source: "camara_editais",
      external_id: "#{n}",
      kind: "edital",
      number: "ED/#{n}/2026",
      title: "Edital #{n}",
      published_at: "2026-12-11"
    }

    Braga.upsert_items([Braga.normalize(Map.merge(base, attrs))])
    merged = Map.merge(base, attrs)
    i = Repo.get_by!(Braga.Item, source: merged.source, external_id: "#{n}")

    i
    |> Ecto.Changeset.change(raw_text: Map.get(attrs, :text, "texto do edital"))
    |> Repo.update!()
  end

  test "pending_items only lists eligible items without a summary" do
    a = item(1)

    _no_text =
      Braga.upsert_items([
        Braga.normalize(%{source: "camara_editais", external_id: "2", published_at: "2026-12-11"})
      ])

    _ata = item(3, %{source: "camara_atas", kind: "ata"})
    ot = item(4, %{source: "camara_atas", kind: "ordem_de_trabalhos"})

    Braga.upsert_items([
      Braga.normalize(%{
        source: "dre2",
        external_id: "9",
        title: "x",
        summary: "sumário",
        published_at: "2026-12-11"
      })
    ])

    ids = Pipeline.pending_items(10) |> Enum.map(& &1.id)
    assert a.id in ids and ot.id in ids
    assert length(ids) == 3

    {:ok, _} = Pipeline.summarize_item(a)
    refute a.id in (Pipeline.pending_items(10) |> Enum.map(& &1.id))
  end

  test "summarize_item stores the triage and is replaced on rerun" do
    a = item(1)

    assert {:ok, %Summary{relevance: "alta", category: "urbanismo", model: "stub"}} =
             Pipeline.summarize_item(a)

    assert {:ok, _} = Pipeline.summarize_item(a)
    assert Repo.aggregate(Summary, :count) == 1
  end

  test "build_digest dedupes, drops routine items and groups by category" do
    titles = [
      "Corte de trânsito na Rua Nova",
      "Corte de trânsito na Rua Nova",
      "Consulta pública do regulamento de resíduos urbanos",
      "Aviso de rotina administrativa"
    ]

    items = for {t, n} <- Enum.with_index(titles, 1), do: item(n, %{title: t})
    for i <- items, do: {:ok, _} = Pipeline.summarize_item(i)
    [a, b, c, d] = Enum.map(items, & &1.id)

    assert {:ok, %Digest{status: "ready"} = dg} = Pipeline.build_digest(~D[2026-12-11])

    assert dg.title == "Dia em Braga"
    assert dg.omitted_item_ids == [d]
    assert Enum.sort(dg.item_ids) == Enum.sort([a, b, c])

    by_title = Map.new(dg.sections, &{&1["title"], &1["entries"]})
    assert [%{"item_ids" => [^a, ^b], "text" => text}] = by_title["Trânsito e mobilidade"]
    assert text =~ "mais 1 aviso semelhante"
    assert [%{"item_ids" => [^c]}] = by_title["Urbanismo e obras"]

    # Rebuilding replaces the day's digest.
    assert {:ok, _} = Pipeline.build_digest(~D[2026-12-11])
    assert Repo.aggregate(Digest, :count) == 1
  end

  test "a failing headline call falls back to a plain title instead of failing the day" do
    i = item(1, %{title: "Corte de trânsito na Rua Nova"})
    {:ok, _} = Pipeline.summarize_item(i)
    Process.put(:headline_fails, true)

    assert {:ok, %Digest{status: "ready", title: "Braga: 11/12/2026"}} =
             Pipeline.build_digest(~D[2026-12-11])
  end

  test "a day with only routine items is empty" do
    i = item(1, %{title: "Aviso de rotina"})
    {:ok, _} = Pipeline.summarize_item(i)
    assert {:ok, %Digest{status: "empty"}} = Pipeline.build_digest(~D[2026-12-11])
  end

  test "a day with no summaries produces an empty digest without calling the model" do
    assert {:ok, %Digest{status: "empty"}} = Pipeline.build_digest(~D[2026-12-10])
    refute_received {:llm, _}
  end

  test "DigestWorker is gated, then summarizes and builds when enabled" do
    a = item(1)
    assert :ok = perform_job(DigestWorker, %{"date" => "2026-12-11"})
    assert Repo.aggregate(Digest, :count) == 0

    Application.put_env(:arcada, :braga_digest, true)
    # First pass queues the missing summary (inline in tests) and waits.
    assert {:snooze, _} = perform_job(DigestWorker, %{"date" => "2026-12-11"})
    assert Pipeline.get_summary(a.id)
    assert :ok = perform_job(DigestWorker, %{"date" => "2026-12-11"})
    assert %Digest{status: "ready"} = Repo.get_by!(Digest, date: ~D[2026-12-11])
  end

  test "backfill enqueues one job per date and ignores the flag" do
    item(1)
    item(2, %{published_at: Date.to_iso8601(Date.utc_today())})
    dates = Pipeline.backfill(14)
    assert length(dates) == 2
    # Inline Oban: each job queued its day's summaries, then snoozed for them.
    assert Repo.aggregate(Summary, :count) == 2
  end
end
