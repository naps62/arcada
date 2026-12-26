defmodule ArcadaWeb.Plugs.PrivateHostTest do
  use ArcadaWeb.ConnCase, async: false

  setup do
    prev = Application.get_env(:arcada, :private_hosts)
    Application.put_env(:arcada, :private_hosts, ["arcada.a.naps.pt"])
    on_exit(fn -> Application.put_env(:arcada, :private_hosts, prev) end)
  end

  test "private host renders both pages, public host and spoofed forward headers get 404", %{
    conn: conn
  } do
    for path <- ["/municipios", "/municipios/braga"] do
      assert conn |> Map.put(:host, "arcada.a.naps.pt") |> get(path) |> html_response(200)

      public = conn |> Map.put(:host, "arcada.naps.pt") |> get(path)
      assert html_response(public, 404) =~ "Página não encontrada"

      spoofed =
        conn
        |> Map.put(:host, "arcada.naps.pt")
        |> put_req_header("x-forwarded-host", "arcada.a.naps.pt")
        |> get(path)

      assert html_response(spoofed, 404)
    end
  end

  test "no private hosts configured: 404 everywhere", %{conn: conn} do
    Application.put_env(:arcada, :private_hosts, [])
    assert conn |> Map.put(:host, "arcada.a.naps.pt") |> get("/municipios") |> html_response(404)
  end

  test "pages are noindex, nofollow and absent from sitemap and RSS", %{conn: conn} do
    conn = conn |> Map.put(:host, "arcada.a.naps.pt")
    html = conn |> get("/municipios/braga") |> html_response(200)
    assert html =~ ~s(content="noindex, nofollow")

    html = conn |> get("/municipios") |> html_response(200)
    assert html =~ ~s(content="noindex, nofollow")

    refute conn |> get("/sitemap.xml") |> response(200) =~ "municipios"
    refute conn |> get("/rss.xml") |> response(200) =~ "municipios"
    refute conn |> get("/") |> html_response(200) =~ "/municipios"
  end
end
