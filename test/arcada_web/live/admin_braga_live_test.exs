defmodule ArcadaWeb.AdminBragaLiveTest do
  use ArcadaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Arcada.Municipalities.Braga

  setup do
    Braga.upsert_items([
      Braga.normalize(%{
        source: "camara_editais",
        external_id: "1",
        kind: "edital",
        title: "Edital do loteamento",
        published_at: "2026-12-11",
        url: "https://x/1"
      }),
      Braga.normalize(%{
        source: "am_wp",
        external_id: "2",
        kind: "Atas",
        title: "Ata da assembleia",
        published_at: "2026-12-01"
      })
    ])

    :ok
  end

  test "shows per-source stats and items", %{conn: conn} do
    {:ok, _lv, html} = live(conn, ~p"/admin/braga")
    assert html =~ "camara_editais"
    assert html =~ "Edital do loteamento"
    assert html =~ "Ata da assembleia"
  end

  test "filters by source and search", %{conn: conn} do
    {:ok, _lv, html} = live(conn, ~p"/admin/braga?source=am_wp")
    assert html =~ "Ata da assembleia"
    refute html =~ "Edital do loteamento"

    {:ok, _lv, html} = live(conn, ~p"/admin/braga?q=loteamento")
    assert html =~ "Edital do loteamento"
    refute html =~ "Ata da assembleia"
  end

  test "opening an item shows its extracted text", %{conn: conn} do
    item = Braga.list_items(source: "camara_editais") |> hd()
    item |> Ecto.Changeset.change(raw_text: "TEXTO EXTRAIDO") |> Arcada.Repo.update!()

    {:ok, _lv, html} = live(conn, ~p"/admin/braga?open=#{item.id}")
    assert html =~ "TEXTO EXTRAIDO"
  end
end
