defmodule ArcadaWeb.MunicipalitiesLiveTest do
  use ArcadaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "map has 308 municipalities and only Braga is a link", %{conn: conn} do
    {:ok, lv, html} = live(conn, ~p"/municipios")

    assert html =~ "1</b> de <b>308</b> municípios acompanhados"
    assert has_element?(lv, "svg#municipality-map")
    assert length(Regex.scan(~r/<path[^>]*class="m( on)?"/, html)) == 308
    assert [_] = Regex.scan(~r/<path[^>]*class="m on"/, html)
    assert html =~ ~s(href="/municipios/braga" aria-label="Braga: ver resumos")
    assert html =~ "Pré-visualização privada"
    assert html =~ "Os restantes 307 ainda não têm resumos."
  end

  test "clicking an unfollowed municipality outlines it and shows the note, Esc clears", %{
    conn: conn
  } do
    {:ok, lv, _} = live(conn, ~p"/municipios")

    html = render_click(lv, "select", %{"slug" => "guimaraes"})
    assert html =~ "Ainda não acompanhamos este município"
    assert has_element?(lv, "#selection-note", "Guimarães")
    assert has_element?(lv, "svg path.m.sel")

    render_click(lv, "clear", %{})
    refute has_element?(lv, "#selection-note")
    refute has_element?(lv, "svg path.m.sel")
  end

  test "close button clears the selection", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/municipios")
    render_click(lv, "select", %{"slug" => "lagoa-acores"})
    assert has_element?(lv, "#selection-note", "Lagoa")
    lv |> element("#selection-note button") |> render_click()
    refute has_element?(lv, "#selection-note")
  end

  test "searching without accents lists Guimarães and keys move the active option", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/municipios")

    html = lv |> form("#municipality-search", %{q: "guimaraes"}) |> render_change()
    assert html =~ ~s(role="option")
    assert html =~ "Guimarães"
    assert html =~ "Sem resumos"

    html = lv |> form("#municipality-search", %{q: "a"}) |> render_change()
    assert html =~ ~s(id="opt-0" role="option" aria-selected="true")
    assert html =~ ~s(aria-activedescendant="opt-0")

    html = render_keydown(lv, "cb_key", %{"key" => "ArrowDown"})
    assert html =~ ~s(aria-activedescendant="opt-1")
    html = render_keydown(lv, "cb_key", %{"key" => "ArrowUp"})
    assert html =~ ~s(aria-activedescendant="opt-0")

    html = lv |> form("#municipality-search", %{q: "xyzxyz"}) |> render_change()
    assert html =~ "Nenhum município com “xyzxyz”."
  end

  test "choosing Braga in the combobox navigates to its page; others select", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/municipios")
    lv |> form("#municipality-search", %{q: "braga"}) |> render_change()
    lv |> form("#municipality-search") |> render_submit()
    assert_redirect(lv, ~p"/municipios/braga")

    {:ok, lv, _} = live(conn, ~p"/municipios")
    lv |> form("#municipality-search", %{q: "porto"}) |> render_change()
    html = render_click(lv, "choose_option", %{"slug" => "porto"})
    assert html =~ "Ainda não acompanhamos"
  end

  test "followed list and A–Z list link to Braga", %{conn: conn} do
    {:ok, lv, _} = live(conn, ~p"/municipios")
    assert has_element?(lv, ".mn-followed a[href='/municipios/braga']", "Braga")
    assert has_element?(lv, "#all-municipalities a[href='/municipios/braga']", "Braga")
    assert has_element?(lv, "#all-municipalities h3", "Açores")
    refute has_element?(lv, "#all-municipalities a[href='/municipios/porto']")
  end
end
