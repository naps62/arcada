defmodule Arcada.Municipalities.BragaTest do
  # async: false — swaps global app env (stub sources, ingest flag).
  use Arcada.DataCase, async: false
  use Oban.Testing, repo: Arcada.Repo

  alias Arcada.Municipalities.Braga
  alias Arcada.Municipalities.Braga.{IngestWorker, Item, SourceRun, TextWorker}
  alias Arcada.Repo

  defmodule StubSources do
    def fetch(name, _opts) do
      case Application.get_env(:arcada, :braga_stub_items, %{}) |> Map.fetch!(name) do
        {:error, _} = err -> err
        items -> {:ok, items}
      end
    end
  end

  defmodule StubText do
    def pdf_text("https://x/ok.pdf"), do: {:ok, "ATA texto"}
    def pdf_text("https://x/big.pdf"), do: {:error, :too_large}
    def pdf_text("https://x/zip.pdf"), do: {:error, :not_pdf}
    def pdf_text("https://x/flaky.pdf"), do: {:error, {:http, 503}}
    def pdf_text("https://x/scan.pdf"), do: {:error, :empty}
  end

  setup do
    prev = Application.get_all_env(:arcada)
    Application.put_env(:arcada, :braga_sources, StubSources)
    Application.put_env(:arcada, :braga_text_fetcher, StubText)

    on_exit(fn ->
      for k <- [:braga_sources, :braga_text_fetcher, :braga_stub_items, :braga_ingest] do
        case Keyword.fetch(prev, k) do
          {:ok, v} -> Application.put_env(:arcada, k, v)
          :error -> Application.delete_env(:arcada, k)
        end
      end
    end)

    :ok
  end

  defp stub(items), do: Application.put_env(:arcada, :braga_stub_items, items)

  defp edital(n, extra \\ %{}) do
    Map.merge(
      %{
        source: "camara_editais",
        external_id: "#{n}",
        kind: "edital",
        number: "ED/#{n}/2026",
        title: "Edital #{n}",
        published_at: "2026-12-11",
        url: "https://x/#{n}",
        pdf_url: "https://x/#{n}.pdf"
      },
      extra
    )
  end

  describe "normalize/1" do
    test "maps source fields, parses the date and keeps extras in metadata" do
      a =
        Braga.normalize(%{
          source: "dre2",
          external_id: 123,
          kind: "Edital",
          title: "T",
          published_at: "2026-12-11",
          url: "https://dr/x",
          emissor: "Município de Braga",
          file_id: nil
        })

      assert a.external_id == "123"
      assert a.published_at == ~D[2026-12-11]
      assert a.source_url == "https://dr/x"
      assert a.metadata == %{emissor: "Município de Braga"}
      assert byte_size(a.content_hash) == 64
    end

    test "bad dates become nil; the hash changes with the title" do
      base = %{source: "s", external_id: "1", title: "A", published_at: "nope"}
      assert Braga.normalize(base).published_at == nil

      refute Braga.normalize(base).content_hash ==
               Braga.normalize(%{base | title: "B"}).content_hash
    end
  end

  describe "ingest/2" do
    test "inserts, then re-running is a no-op on counts" do
      stub(%{"editais" => [edital(1), edital(2)]})

      assert {:ok, %{fetched: 2, inserted: 2}} = Braga.ingest("editais")
      assert {:ok, %{fetched: 2, inserted: 0}} = Braga.ingest("editais")
      assert Repo.aggregate(Item, :count) == 2
    end

    test "refreshes source fields but never clobbers fetched text" do
      stub(%{"editais" => [edital(1)]})
      {:ok, _} = Braga.ingest("editais")
      item = Repo.get_by!(Item, external_id: "1")
      item |> Ecto.Changeset.change(raw_text: "kept", text_status: "ok") |> Repo.update!()

      stub(%{"editais" => [edital(1, %{title: "Edital 1 (rectificado)"})]})
      {:ok, _} = Braga.ingest("editais")

      item = Repo.get_by!(Item, external_id: "1")
      assert item.title == "Edital 1 (rectificado)"
      assert item.raw_text == "kept"
      assert item.text_status == "ok"
    end

    test "duplicates within one fetch collapse" do
      stub(%{"editais" => [edital(1), edital(1)]})
      assert {:ok, %{fetched: 1}} = Braga.ingest("editais")
    end

    test "records a successful run and an error run" do
      stub(%{"editais" => [edital(1)], "atas" => {:error, :boom}})

      assert {:ok, _} = Braga.ingest("editais")
      assert {:error, :boom} = Braga.ingest("atas")

      ok = Repo.get_by!(SourceRun, source: "editais")
      assert ok.fetched == 1 and ok.last_error == nil and ok.last_success_at

      bad = Repo.get_by!(SourceRun, source: "atas")
      assert bad.last_error =~ "boom"
      assert bad.last_success_at == nil
    end

    test "list_items and stats read it back" do
      stub(%{"editais" => [edital(1), edital(2, %{published_at: "2026-12-12"})]})
      {:ok, _} = Braga.ingest("editais")

      assert [%{external_id: "2"}, %{external_id: "1"}] =
               Braga.list_items(source: "camara_editais")

      assert [%{source: "camara_editais", items: 2, with_pdf: 2, with_text: 0}] = Braga.stats()
      assert [%{source: "editais", fetched: 2}] = Braga.runs()
    end
  end

  describe "IngestWorker" do
    test "does nothing while ingestion is disabled" do
      stub(%{"editais" => [edital(1)]})
      Application.put_env(:arcada, :braga_ingest, false)

      assert :ok = perform_job(IngestWorker, %{"source" => "editais"})
      assert Repo.aggregate(Item, :count) == 0
    end

    test "ingests when enabled and surfaces errors for retry" do
      stub(%{"editais" => [edital(1)], "atas" => {:error, :down}})
      Application.put_env(:arcada, :braga_ingest, true)

      assert :ok = perform_job(IngestWorker, %{"source" => "editais"})
      assert Repo.aggregate(Item, :count) == 1
      assert {:error, :down} = perform_job(IngestWorker, %{"source" => "atas"})
    end
  end

  describe "TextWorker" do
    setup do
      stub(%{
        "editais" =>
          for(n <- ~w(ok big zip flaky scan), do: edital(n, %{pdf_url: "https://x/#{n}.pdf"})) ++
            [edital("nopdf", %{pdf_url: nil})]
      })

      {:ok, _} = Braga.ingest("editais")
      Application.put_env(:arcada, :braga_ingest, true)
      :ok
    end

    test "stores text and labels failures" do
      assert :ok = perform_job(TextWorker, %{})
      by_id = Item |> Repo.all() |> Map.new(&{&1.external_id, &1})

      assert %{raw_text: "ATA texto", text_status: "ok", text_fetched_at: %DateTime{}} =
               by_id["ok"]

      assert %{text_status: "too_large", raw_text: nil} = by_id["big"]
      assert %{text_status: "not_pdf"} = by_id["zip"]
      assert %{text_status: "http_error", text_attempts: 1} = by_id["flaky"]
      assert %{text_status: "empty", raw_text: nil, text_attempts: 3} = by_id["scan"]
      assert %{text_status: nil} = by_id["nopdf"]
    end

    test "gives up on a flaky document after three attempts and skips finished ones" do
      for _ <- 1..4, do: perform_job(TextWorker, %{})

      by_id = Item |> Repo.all() |> Map.new(&{&1.external_id, &1})
      assert by_id["flaky"].text_attempts == 3
      assert TextWorker.pending(10) == []
    end
  end

  describe "TextWorker sources" do
    test "includes the Código Regulamentar versions" do
      stub(%{
        "codigo_regulamentar" => [
          %{
            source: "codigo_regulamentar",
            external_id: "CRMB_v1",
            kind: "regulamento_versao",
            title: "Código Regulamentar",
            pdf_url: "https://x/ok.pdf"
          }
        ]
      })

      {:ok, _} = Braga.ingest("codigo_regulamentar")
      Application.put_env(:arcada, :braga_ingest, true)
      assert :ok = perform_job(TextWorker, %{})
      assert %{raw_text: "ATA texto", text_status: "ok"} = Repo.one(Item)
    end
  end

  describe "backfill/1" do
    test "loads history and text without BRAGA_INGEST being on" do
      stub(%{
        "editais" => for(n <- ~w(ok big), do: edital(n, %{pdf_url: "https://x/#{n}.pdf"}))
      })

      Application.put_env(:arcada, :braga_ingest, false)

      jobs = Braga.backfill(%{"editais" => 3})

      # Oban runs jobs inline in tests, so the work has already happened.
      assert [%{args: %{"source" => "editais", "max_pages" => 3, "backfill" => true}}, _text] =
               jobs

      by_id = Item |> Repo.all() |> Map.new(&{&1.external_id, &1})
      assert by_id["ok"].raw_text == "ATA texto"
      assert by_id["big"].text_status == "too_large"
    end

    test "a plain job still does nothing while disabled" do
      stub(%{"editais" => [edital(1)]})
      Application.put_env(:arcada, :braga_ingest, false)
      assert :ok = perform_job(IngestWorker, %{"source" => "editais", "backfill" => false})
      assert Repo.aggregate(Item, :count) == 0
    end
  end
end
