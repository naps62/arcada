defmodule ArcadaWeb.MunicipalityLiveTest do
  use ArcadaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Arcada.Municipalities.Braga
  alias Arcada.Municipalities.Braga.Digest
  alias Arcada.Repo

  defp item!(attrs) do
    attrs = Map.merge(%{kind: "edital", published_at: "2026-12-18"}, attrs)
    Braga.upsert_items([Braga.normalize(attrs)])
    Braga.list_items(source: attrs.source) |> Enum.find(&(&1.external_id == attrs.external_id))
  end

  defp digest!(attrs) do
    base = %{status: "ready", sections: [], item_ids: [], omitted_item_ids: []}
    Repo.insert!(struct!(Digest, Map.merge(base, attrs)))
  end

  describe "with digests" do
    setup do
      a =
        item!(%{
          source: "camara_editais",
          external_id: "a",
          number: "ED/1136/2026",
          title: "Edital loteamento",
          url: "https://camara.example/ed1136",
          pdf_url: "https://camara.example/ed1136.pdf"
        })

      b =
        item!(%{
          source: "dre2",
          external_id: "b",
          number: "1583/2026",
          title: "Aviso DR",
          url: "https://dre.example/1583",
          pdf_url: "https://dre.example/1583"
        })

      r =
        item!(%{
          source: "camara_editais",
          external_id: "r",
          number: "ED/1/2026",
          title: "Abandono de veículo",
          url: "https://camara.example/r1"
        })

      digest!(%{
        date: ~D[2026-12-18],
        generated_at: ~U[2026-12-19 17:50:00Z],
        sections: [
          %{
            "title" => "Urbanismo e obras",
            "entries" => [
              %{
                "headline" => "Novo loteamento",
                "text" => "Texto do loteamento.",
                "item_ids" => [a.id]
              }
            ]
          },
          %{
            "title" => "Outros avisos",
            "entries" => [
              %{
                "headline" => "Aviso do Estado",
                "text" => "Texto do aviso.",
                "item_ids" => [b.id]
              }
            ]
          }
        ],
        item_ids: [a.id, b.id],
        omitted_item_ids: [r.id]
      })

      digest!(%{
        date: ~D[2026-12-16],
        status: "empty",
        generated_at: ~U[2026-12-17 17:50:00Z],
        omitted_item_ids: [r.id]
      })

      %{a: a, b: b}
    end

    test "lists day sections newest first with stories and source links", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/municipios/braga")

      assert html =~ "Pré-visualização privada"
      assert has_element?(lv, "h1", "Braga")
      assert html =~ "Distrito de Braga"
      assert html =~ "Atualizado"
      assert html =~ "19 de dezembro de 2026, 17h50"

      [first, second] = Regex.scan(~r/id="day-([\d-]+)"/, html) |> Enum.map(&List.last/1)
      assert {first, second} == {"2026-12-18", "2026-12-16"}

      assert has_element?(lv, "#day-2026-12-18 .mn-day-head span", "2 resumos")
      assert has_element?(lv, "#day-2026-12-18 article .mn-kicker", "Urbanismo e obras")

      assert has_element?(
               lv,
               ~s(#day-2026-12-18 h3 a[href="https://camara.example/ed1136"][target="_blank"]),
               "Novo loteamento"
             )

      assert has_element?(lv, "#day-2026-12-18 .sf", "Texto do loteamento.")
      assert has_element?(lv, "#day-2026-12-18 .doc .src", "Câmara")
      assert has_element?(lv, "#day-2026-12-18 .doc a", "Edital ED/1136/2026")
      assert has_element?(lv, "#day-2026-12-18 .doc .src", "DR 2.ª série")
      assert has_element?(lv, "#day-2026-12-18 .doc", "Edital n.º 1583/2026")
    end

    test "PDF link only when it differs from the source link", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/municipios/braga")
      assert has_element?(lv, ~s(a[href="https://camara.example/ed1136.pdf"]), "PDF")
      refute has_element?(lv, ~s(a[href="https://dre.example/1583"]), "PDF")
    end

    test "empty day and routine disclosure", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/municipios/braga")

      assert has_element?(lv, "#day-2026-12-16 .mn-day-head span", "sem resumos")
      assert has_element?(lv, "#day-2026-12-16 .mn-empty-day", "Nada de relevante neste dia.")

      assert has_element?(
               lv,
               "#day-2026-12-16 details summary",
               "1 documento de rotina sem resumo"
             )

      assert has_element?(
               lv,
               ~s(#day-2026-12-16 details a[href="https://camara.example/r1"][target="_blank"]),
               "Abandono de veículo"
             )
    end

    test "theme bar counts match the entries and filtering works", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/municipios/braga")

      assert has_element?(lv, ".mn-slink", "Urbanismo e obras")
      assert html =~ ~r|Urbanismo e obras</span>\s*<span class="n">1</span>|
      assert length(Regex.scan(~r/<article class="mn-story"/, html)) == 2

      {:ok, lv, html} = live(conn, ~p"/municipios/braga?tema=urbanismo-e-obras")
      assert length(Regex.scan(~r/<article class="mn-story"/, html)) == 1
      assert has_element?(lv, "h3", "Novo loteamento")
      refute has_element?(lv, "h3", "Aviso do Estado")
      refute html =~ "documento de rotina"
      refute html =~ "id=\"day-2026-12-16\""

      {:ok, lv, _} = live(conn, ~p"/municipios/braga?tema=saude")
      assert has_element?(lv, ".mn-empty", "Nada a mostrar em “saude”.")
      assert has_element?(lv, ".mn-empty a", "Ver tudo")
    end

    test "end of feed shows the oldest date", %{conn: conn} do
      {:ok, lv, _} = live(conn, ~p"/municipios/braga")
      assert has_element?(lv, ".mn-end", "Início do arquivo · 16 de dezembro de 2026")
      refute has_element?(lv, "#feed-sentinel")
    end
  end

  test "infinite scroll loads older days ten at a time", %{conn: conn} do
    for n <- 1..12 do
      digest!(%{date: Date.add(~D[2026-11-01], n), generated_at: ~U[2026-12-01 10:00:00Z]})
    end

    {:ok, lv, html} = live(conn, ~p"/municipios/braga")
    assert length(Regex.scan(~r/class="mn-day"/, html)) == 10
    assert has_element?(lv, "#feed-sentinel")
    refute has_element?(lv, ".mn-end")

    html = render_hook(lv, "load-more", %{})
    assert length(Regex.scan(~r/class="mn-day"/, html)) == 12
    refute has_element?(lv, "#feed-sentinel")
    assert has_element?(lv, ".mn-end", "Início do arquivo · 2 de novembro de 2026")
  end

  test "no digests yet shows the empty state", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/municipios/braga")
    assert has_element?(lv, ".mn-empty", "Ainda não há resumos para Braga.")
  end

  test "unknown or unfollowed slug is a 404", %{conn: conn} do
    for slug <- ["porto", "nao-existe"] do
      assert_raise ArcadaWeb.NotFoundError, fn -> live(conn, "/municipios/#{slug}") end
    end

    assert_error_sent 404, fn -> get(conn, "/municipios/porto") end
  end
end
