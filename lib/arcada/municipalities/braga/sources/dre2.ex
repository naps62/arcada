defmodule Arcada.Municipalities.Braga.Sources.Dre2 do
  @moduledoc """
  PROTOTYPE (local exploration only). Lists Diário da República Série II acts
  whose `emissor` is "Município de Braga", via the same OutSystems
  `PesquisaResultado/DataActionGetPesquisas` call the advanced-search page uses.

  Reuses `Arcada.Scraper.Client.bootstrap/1` for cookies/CSRF/moduleVersion. The
  search `apiVersion` hash rotates on DRE deploys; a rotated hash is reported.
  The request body template was captured from the live page and lives in
  `priv/municipalities/braga/dre2_search_request.json`.
  """

  alias Arcada.Scraper.Client

  @path "/dr/screenservices/dr/Pesquisas/PesquisaResultado/DataActionGetPesquisas"
  @emissor "Município de Braga"
  @default_api_version "PRsQKjEXDVBC3ZSqkS8k6A"

  # The page sends the emitter as a *quoted* phrase (an Elasticsearch phrase match);
  # an unquoted value silently matches nothing.

  @doc "Fetch up to `max_pages` pages of results. Returns `{:ok, %{total: n, items: [map]}}`."
  def fetch(opts \\ []) do
    max_pages = Keyword.get(opts, :max_pages, 3)
    emissor = Keyword.get(opts, :emissor, @emissor)

    with {:ok, client} <- Client.new() |> Client.bootstrap() do
      pages(client, emissor, max_pages, 0, [], nil)
    end
  end

  defp pages(_client, _emissor, 0, _start, acc, total),
    do: {:ok, %{total: total, items: Enum.reverse(acc) |> List.flatten()}}

  defp pages(client, emissor, left, start, acc, _total) do
    case search(client, emissor, start) do
      {:ok, %{total: total, hits: []}} ->
        pages(client, emissor, 0, start, acc, total)

      {:ok, %{total: total, hits: hits}} ->
        items = Enum.map(hits, &normalize/1)
        pages(client, emissor, left - 1, start + length(hits), [items | acc], total)

      {:error, _} = err ->
        err
    end
  end

  defp search(client, emissor, start) do
    body = request_body(client, emissor, start)

    req =
      Req.new(
        base_url: client.base_url,
        url: @path,
        method: :post,
        json: body,
        headers: %{
          "x-requested-with" => "XMLHttpRequest",
          "x-csrftoken" => client.crf,
          # Without the explicit charset the server reads the body as Latin-1 and
          # accented filter values ("Município") silently match nothing.
          "content-type" => "application/json; charset=UTF-8",
          "cookie" => client.cookie
        },
        retry: :transient
      )

    with {:ok, %{status: 200, body: %{"versionInfo" => vi, "data" => data}}} <-
           Req.request(req),
         false <- vi["hasApiVersionChanged"] == true,
         {:ok, es} <- Jason.decode(get_in(data, ["Resultado"]) || "") do
      {:ok,
       %{
         total: get_in(es, ["hits", "total", "value"]),
         hits: es |> get_in(["hits", "hits"]) |> List.wrap()
       }}
    else
      true -> {:error, :api_version_rotated}
      {:ok, other} -> {:error, {:unexpected, other}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp request_body(client, emissor, start) do
    :arcada
    |> :code.priv_dir()
    |> Path.join("municipalities/braga/dre2_search_request.json")
    |> File.read!()
    |> Jason.decode!()
    |> put_in(["versionInfo", "moduleVersion"], client.module_version)
    |> put_in(["versionInfo", "apiVersion"], api_version())
    |> put_in(["clientVariables"], %{"Session_GUID" => client.session_guid})
    |> put_in(["screenData", "variables", "FiltrosDePesquisa", "sumario"], "")
    |> put_in(["screenData", "variables", "FiltrosDePesquisa", "emissor", "List"], [
      ~s("#{emissor}")
    ])
    |> put_in(["screenData", "variables", "StartIndex"], start)
  end

  defp api_version,
    do: Application.get_env(:arcada, __MODULE__, [])[:api_version] || @default_api_version

  defp normalize(%{"_source" => s}) do
    %{
      source: "dre2",
      external_id: to_string(s["dbId"]),
      kind: s["tipo"],
      number: s["numero"],
      title: s["title"],
      summary: strip_tags(s["sumario"]),
      emissor: s["emissor"],
      published_at: s["dataPublicacao"],
      dr_series: s["serie"],
      pages: [s["paginaInicial"], s["paginaFinal"]],
      file_id: s["fileId"],
      url: detail_url(s)
    }
  end

  # Canonical detail page: /dr/detalhe/<tipo-slug>/<numeroInt>-<ano>-<dbId>.
  # Checked against live pages: "Aviso (extrato)" → aviso-extrato, "Anúncio de
  # procedimento" → anuncio-procedimento, and a "29903/2026/2" number is written
  # 29903-2026-<dbId> (the trailing /2 is dropped).
  defp detail_url(%{"tipo" => tipo, "numero" => numero, "dbId" => db_id} = s)
       when is_binary(tipo) and is_binary(numero) do
    # "29903/2026/2" → 29903 + 2026; some types carry no `ano` field, so the
    # year comes from the number itself.
    [n, year | _] = String.split(numero, "/") ++ [String.slice(s["dataPublicacao"] || "", 0, 4)]

    slug =
      tipo
      |> String.normalize(:nfd)
      |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.split("-", trim: true)
      |> Enum.reject(&(&1 in ~w(de do da)))
      |> Enum.join("-")

    "https://diariodarepublica.pt/dr/detalhe/#{slug}/#{n}-#{year}-#{db_id}"
  end

  defp detail_url(_), do: nil

  defp strip_tags(nil), do: nil
  defp strip_tags(html), do: html |> String.replace(~r/<[^>]+>/, " ") |> String.trim()
end
