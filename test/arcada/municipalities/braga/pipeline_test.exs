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
        schema["required"] == ["title"] ->
          if Process.get(:headline_fails),
            do: {:error, :unparseable_reply},
            else:
              {:ok, %{"title" => Process.get(:headline_title, "Dia em Braga; segundo assunto")},
               %{model: "stub"}}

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
      "Discussão pública do plano de pormenor da Rua Nova",
      "Aviso de rotina administrativa"
    ]

    items = for {t, n} <- Enum.with_index(titles, 1), do: item(n, %{title: t})
    for i <- items, do: {:ok, _} = Pipeline.summarize_item(i)
    [a, b, c, d] = Enum.map(items, & &1.id)

    assert {:ok, %Digest{status: "ready"} = dg} = Pipeline.build_digest(~D[2026-12-11])

    assert dg.title == "Dia em Braga"
    assert dg.intro == nil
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

  test "similar notices for different processes stay separate; the same process merges across sources" do
    mk = fn n, title, extra -> item(n, Map.merge(%{title: title}, extra)) end

    a = mk.(1, "Alteração à licença do loteamento Lomar — Processo n.º 111/2025", %{})
    b = mk.(2, "Alteração à licença do loteamento Lomar — Processo n.º 222/2025", %{})
    # Same process as `a`, published again by the Diário da República.
    c =
      mk.(3, "x", %{
        source: "dre2",
        kind: "Edital",
        summary: "Alteração à licença do loteamento Lomar — Processo n.º 111/2025"
      })

    Repo.get!(Braga.Item, c.id) |> Ecto.Changeset.change(title: nil) |> Repo.update!()

    for i <- [a, b, c], do: {:ok, _} = Pipeline.summarize_item(Repo.get!(Braga.Item, i.id))
    # The stub headlines each item from its title line; give the DRE twin a's headline.
    s = Pipeline.get_summary(c.id)
    s |> Ecto.Changeset.change(headline: Pipeline.get_summary(a.id).headline) |> Repo.update!()

    {:ok, dg} = Pipeline.build_digest(~D[2026-12-11])
    entries = dg.sections |> Enum.flat_map(& &1["entries"]) |> Enum.map(& &1["item_ids"])

    assert Enum.sort(entries) == Enum.sort([[a.id, c.id], [b.id]])
  end

  test "an item the model filed under outro is placed by keyword" do
    i = item(1, %{title: "Alteração ao loteamento da Rua Nova"})
    {:ok, s} = Pipeline.summarize_item(i)
    s |> Ecto.Changeset.change(category: "outro") |> Repo.update!()

    {:ok, dg} = Pipeline.build_digest(~D[2026-12-11])
    assert [%{"title" => "Urbanismo e obras"}] = dg.sections
  end

  test "vehicle-abandonment notices are dropped as routine even when triaged alta" do
    i = item(1, %{title: "Notificação - Abandono Veículo 53-51-PM"})
    {:ok, _} = Pipeline.summarize_item(i)
    keep = item(2, %{title: "Discussão pública do plano de pormenor da Rua Nova"})
    {:ok, _} = Pipeline.summarize_item(keep)

    {:ok, dg} = Pipeline.build_digest(~D[2026-12-11])
    assert dg.omitted_item_ids == [i.id]
    assert dg.item_ids == [keep.id]
  end

  test "repeated generic headlines get their process number appended" do
    a = item(1, %{title: "Discussão pública de loteamento — Processo n.º 111/2025"})
    b = item(2, %{title: "Discussão pública de loteamento — Processo n.º 222/2025"})
    for i <- [a, b], do: {:ok, _} = Pipeline.summarize_item(i)
    # The stub headlines from the title; force identical generic headlines.
    for i <- [a, b],
        do:
          Pipeline.get_summary(i.id)
          |> Ecto.Changeset.change(headline: "Discussão pública")
          |> Repo.update!()

    {:ok, dg} = Pipeline.build_digest(~D[2026-12-11])

    heads =
      dg.sections |> Enum.flat_map(& &1["entries"]) |> Enum.map(& &1["headline"]) |> Enum.sort()

    assert heads == ["Discussão pública (n.º 111/2025)", "Discussão pública (n.º 222/2025)"]
  end

  test "a title listing several topics keeps the first one" do
    {:ok, _} = Pipeline.summarize_item(item(1, %{title: "Corte de trânsito na Rua Nova"}))
    Process.put(:headline_title, "Cortes de trânsito, loteamento em Crespos e concurso público")
    {:ok, dg} = Pipeline.build_digest(~D[2026-12-11])
    assert dg.title == "Cortes de trânsito"
  end

  test "a long joined title is clamped to its first topic" do
    {:ok, _} = Pipeline.summarize_item(item(1, %{title: "Corte de trânsito na Rua Nova"}))
    {:ok, dg} = Pipeline.build_digest(~D[2026-12-11])
    refute dg.title =~ ";"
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
