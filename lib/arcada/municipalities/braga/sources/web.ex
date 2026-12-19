defmodule Arcada.Municipalities.Braga.Sources.Web do
  @moduledoc """
  PROTOTYPE (local exploration only). HTML/RSS/WP-REST sources for Braga:

    * `news/1`      — Câmara news RSS (legacy www, `feed.php?id=1`) and agenda (`id=2`)
    * `am_posts/1`  — Assembleia Municipal WordPress REST (`/wp-json/wp/v2/posts`)
    * `atas/1`      — Câmara "Documentos das Reuniões" listing (legacy www, cookie-gated)
    * `editais/1`, `regulamentos/1` — same listing shape on the legacy site
    * `codigo_regulamentar/0` — consolidated-code versions (legacy site)

  Every function returns `{:ok, [item]}` with items in one loose shape
  (`source`, `external_id`, `kind`, `title`, `published_at`, `url`, ...) so the
  probe can compare them. Regex parsing on purpose: this is exploration, not the
  final parser.
  """

  alias Arcada.Municipalities.Braga.PdfText

  @flap_retries 6
  @ua "Mozilla/5.0 (compatible; ArcadaProbe/0.1; +https://arcada.naps.pt)"
  @www "https://www.cm-braga.pt"
  @am "https://am-braga.pt"

  # --- news / agenda RSS -------------------------------------------------

  def news(feed_id \\ 1) do
    with {:ok, body} <- get("#{@www}/script/feed.php?id=#{feed_id}") do
      items =
        for [chunk] <- Regex.scan(~r|<item>.*?</item>|s, body) do
          %{
            source: "news_rss_#{feed_id}",
            external_id: tag(chunk, "guid"),
            kind: if(feed_id == 1, do: "noticia", else: "agenda"),
            title: tag(chunk, "title"),
            published_at: chunk |> tag("pubDate") |> rfc822_date(),
            url: tag(chunk, "link"),
            summary: chunk |> tag("description") |> html_text() |> String.slice(0, 400),
            has_enclosure: String.contains?(chunk, "<enclosure")
          }
        end

      {:ok, items}
    end
  end

  # --- Assembleia Municipal (WordPress REST) ------------------------------

  def am_posts(max_pages \\ 2) do
    cats = am_categories()

    items =
      1..max_pages
      |> Enum.flat_map(fn page ->
        url =
          "#{@am}/wp-json/wp/v2/posts?per_page=100&page=#{page}" <>
            "&_fields=id,date,slug,link,title,categories,content"

        case get(url, json: true) do
          {:ok, list} when is_list(list) -> list
          _ -> []
        end
      end)
      |> Enum.map(fn p ->
        content = get_in(p, ["content", "rendered"]) || ""

        %{
          source: "am_wp",
          external_id: to_string(p["id"]),
          kind: p["categories"] |> Enum.map(&Map.get(cats, &1, "?")) |> Enum.join(","),
          title: html_text(get_in(p, ["title", "rendered"])),
          published_at: String.slice(p["date"], 0, 10),
          url: p["link"],
          pdf_links: Regex.scan(~r|href="([^"]+\.pdf)"|i, content) |> Enum.map(&List.last/1),
          text_chars: content |> html_text() |> String.length()
        }
      end)

    {:ok, items}
  end

  defp am_categories do
    case get("#{@am}/wp-json/wp/v2/categories?per_page=100&_fields=id,name", json: true) do
      {:ok, list} when is_list(list) -> Map.new(list, &{&1["id"], &1["name"]})
      _ -> %{}
    end
  end

  # --- Câmara document listings (legacy www, cookie-gated) ----------------
  #
  # All three listings share one HTML shape:
  #   <li><h6 title="ID or title">…</h6><span class="date">dd/mm/yyyy</span>?
  #       <p title="description">…</p><a href="./…/item/item-1-N/download">…</a></li>

  @listings %{
    atas: {"/pt/0502/municipio/camara-municipal/reunioes/documentos-das-reunioes", "ata"},
    editais: {"/pt/0502/municipio/camara-municipal/apoio-ao-cidadao/editais", "edital"},
    regulamentos:
      {"/pt/0502/municipio/camara-municipal/apoio-ao-cidadao/regulamentos", "regulamento"}
  }

  def atas(max_pages \\ 2), do: listing(:atas, max_pages)
  def editais(max_pages \\ 2), do: listing(:editais, max_pages)
  def regulamentos(max_pages \\ 2), do: listing(:regulamentos, max_pages)

  def listing(name, max_pages) do
    {path, kind} = Map.fetch!(@listings, name)
    cookie = www_cookie()

    items =
      for page <- 1..max_pages,
          {:ok, html} <- [get("#{@www}#{path}/page/#{page}", cookie: cookie)],
          [li] <- Regex.scan(~r|<li>\s*<h6 .*?</li>|s, html),
          item = parse_li(li, name, kind),
          item != nil do
        item
      end

    {:ok, Enum.uniq_by(items, & &1.external_id)}
  end

  defp parse_li(li, name, kind) do
    with [_, title] <- Regex.run(~r|<h6 title="([^"]*)"|, li),
         [_, href] <- Regex.run(~r|href="\./([^"]*item-1-\d+[^"]*)"|, li),
         [_, id] <- Regex.run(~r/item-1-(\d+)/, href) do
      desc =
        case Regex.run(~r|<p title="([^"]*)"|, li),
          do: (
            [_, d] -> html_text(d)
            _ -> nil
          )

      published =
        case Regex.run(~r|<span class="date">(\d\d)/(\d\d)/(\d{4})</span>|, li) do
          [_, d, m, y] -> "#{y}-#{m}-#{d}"
          _ -> title |> pt_date() |> to_iso()
        end

      %{
        source: "camara_#{name}",
        external_id: id,
        # Atas listing mixes atas and "Ordem de Trabalhos" documents in one list.
        kind: if(name == :atas, do: ata_kind(title <> " " <> (desc || "")), else: kind),
        number: if(name == :editais, do: title, else: nil),
        title: html_text(if(name == :editais and desc, do: desc, else: title)),
        published_at: published,
        url: "#{@www}/#{href}",
        pdf_url: "#{@www}/#{href}"
      }
    else
      _ -> nil
    end
  end

  defp ata_kind(t) do
    cond do
      t =~ ~r/^Ata/i -> "ata"
      t =~ ~r/Ordem de Trabalhos/i -> "ordem_de_trabalhos"
      true -> "outro"
    end
  end

  @doc """
  Download a document (capped) and extract its text with `pdftotext`. A ZIP of
  PDFs (most atas) is expanded; see `Arcada.Municipalities.Braga.PdfText`.
  Returns `{:ok, text}` or
  `{:error, :too_large | :not_pdf | :empty | :no_pdftotext | {:http, n} | term}`.
  """
  def pdf_text(url) do
    with pdftotext when is_binary(pdftotext) <-
           System.find_executable("pdftotext") || {:error, :no_pdftotext} do
      path = Path.join(System.tmp_dir!(), "braga_#{System.unique_integer([:positive])}.bin")

      try do
        with :ok <- capped_download(url, www_cookie(), path) do
          PdfText.extract(path, &run_pdftotext(pdftotext, &1))
        end
      after
        File.rm(path)
      end
    end
  end

  defp run_pdftotext(pdftotext, path) do
    case System.cmd(pdftotext, ["-layout", path, "-"], stderr_to_stdout: true) do
      {text, 0} ->
        clean =
          text
          |> String.replace_invalid("")
          |> String.replace(<<0>>, "")
          |> String.replace(~r/[^\P{C}\n\f\t]/u, "")

        {:ok, clean}

      {out, code} ->
        {:error, {:pdftotext, code, String.slice(out, 0, 200)}}
    end
  end

  @doc "Probe a document for the exploration task: size, magic bytes, text length."
  def probe_pdf(url, opts \\ []) do
    with {:ok, text} <- pdf_text(url) do
      {:ok,
       %{
         text_chars: String.length(text),
         text_sample: String.slice(text, 0, 600),
         text: if(opts[:full], do: text)
       }}
    end
  end

  # Streams the body to `path`, giving up past `@max_pdf_bytes`. Atas are ZIPs of
  # PDFs that reach ~100 MB, so the cap is generous; it only stops runaway files.
  @max_pdf_bytes 250_000_000

  defp capped_download(url, cookie, path) do
    collect = fn {:data, data}, {req, resp} ->
      written = (resp.private[:written] || 0) + byte_size(data)

      if written > @max_pdf_bytes do
        {:halt, {req, Req.Response.put_private(resp, :too_large, true)}}
      else
        File.write!(path, data, [:append, :binary])
        {:cont, {req, Req.Response.put_private(resp, :written, written)}}
      end
    end

    File.write!(path, "")

    case Req.get(url,
           headers: [{"user-agent", @ua}, {"cookie", cookie}],
           receive_timeout: 120_000,
           retry: false,
           into: collect
         ) do
      {:ok, %{private: %{too_large: true}}} -> {:error, :too_large}
      {:ok, %{status: 200}} -> :ok
      {:ok, %{status: st}} -> {:error, {:http, st}}
      {:error, e} -> {:error, e}
    end
  end

  # --- Código Regulamentar (legacy www) ---------------------------------------
  # `<li><a href=".../CRMB_….pdf">N.ª alteração</a></li>` then `<p>Em vigor desde … até …</p>`.

  def codigo_regulamentar do
    path = "/pt/0101/municipio/camara-municipal/codigo-regulamentar/historico"

    with {:ok, html} <- get("#{@www}#{path}", cookie: www_cookie()) do
      versions = parse_codigo(html)

      {:ok,
       for {pdf, label, vigor} <- versions do
         %{
           source: "codigo_regulamentar",
           external_id: pdf |> Path.basename() |> Path.rootname(),
           kind: "regulamento_versao",
           title: "Código Regulamentar — " <> html_text(label),
           published_at: nil,
           in_force: vigor && html_text(vigor),
           pdf_url: pdf,
           url: "#{@www}#{path}"
         }
       end}
    end
  end

  # Version entries are `<li><a href=PDF>label</a></li>`; the "Em vigor …" text
  # sits in a following <p>, before the next version link.
  defp parse_codigo(html) do
    links =
      Regex.scan(
        ~r|<li>\s*<a href="([^"]+\.pdf)"[^>]*>([^<]*)</a>|,
        html,
        return: :index
      )

    links
    |> Enum.with_index()
    |> Enum.map(fn {[{start, len}, {ps, pl}, {ls, ll}], i} ->
      stop =
        case Enum.at(links, i + 1) do
          [{next_start, _} | _] -> next_start
          nil -> byte_size(html)
        end

      between = binary_part(html, start + len, stop - (start + len))

      # Older entries carry the range inside the <li>, newer ones in the next <p>.
      vigor =
        case Regex.run(~r/Em vigor.*?(?=<\/p>|<\/li>)/s, between) do
          [v] -> v |> String.replace(~r/<[^>]+>/, "")
          _ -> nil
        end

      {binary_part(html, ps, pl), binary_part(html, ls, ll), vigor}
    end)
  end

  # --- helpers -------------------------------------------------------------

  # The legacy site 302s to itself once to set PHPSESSID, then serves content.
  defp www_cookie do
    case Req.get("#{@www}/pt", headers: [{"user-agent", @ua}], redirect: false, retry: false) do
      {:ok, resp} ->
        resp.headers
        |> Map.get("set-cookie", [])
        |> Enum.map(&(&1 |> String.split(";") |> hd()))
        |> Enum.join("; ")

      _ ->
        ""
    end
  end

  # `json: true` decodes JSON; `raw: true` returns undecoded bytes (PDFs); otherwise text.
  defp get(url, opts \\ []) do
    headers = [{"user-agent", @ua}] ++ if(c = opts[:cookie], do: [{"cookie", c}], else: [])

    req_opts = [
      headers: headers,
      receive_timeout: 30_000,
      retry: :transient,
      decode_body: !!opts[:json]
    ]

    get_with_flap_retry(url, req_opts, @flap_retries)
  end

  # www.cm-braga.pt is load-balanced between the legacy Apache site and another
  # nginx backend that answers 404 for the legacy paths (seen on ~60% of feed
  # requests during the site migration). A fresh request usually lands on Apache,
  # so retry a 404 a few times before giving up.
  defp get_with_flap_retry(url, req_opts, left) do
    case Req.get(url, req_opts) do
      {:ok, %{status: 200, body: body}} ->
        {:ok, body}

      {:ok, %{status: 404}} when left > 0 ->
        Process.sleep(flap_delay())
        get_with_flap_retry(url, req_opts, left - 1)

      {:ok, %{status: s}} ->
        {:error, {:http, s, url}}

      {:error, e} ->
        {:error, e}
    end
  end

  defp flap_delay, do: Application.get_env(:arcada, :braga_flap_delay_ms, 700)

  defp tag(xml, name) do
    case Regex.run(~r|<#{name}[^>]*>(?:<!\[CDATA\[)?(.*?)(?:\]\]>)?</#{name}>|s, xml) do
      [_, v] -> String.trim(v)
      _ -> nil
    end
  end

  defp html_text(nil), do: nil

  defp html_text(html) do
    html
    |> String.replace(~r/<[^>]+>/, " ")
    |> decode_entities()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  # Named entities the Braga sites actually emit (Latin accents, ordinals, dashes).
  @entities %{
    "nbsp" => " ",
    "amp" => "&",
    "quot" => "\"",
    "lt" => "<",
    "gt" => ">",
    "ordf" => "ª",
    "ordm" => "º",
    "ccedil" => "ç",
    "Ccedil" => "Ç",
    "ndash" => "–",
    "mdash" => "—",
    "hellip" => "…",
    "laquo" => "«",
    "raquo" => "»",
    "lsquo" => "‘",
    "rsquo" => "’",
    "ldquo" => "“",
    "rdquo" => "”"
  }

  defp decode_entities(text) do
    text
    |> then(
      &Regex.replace(~r/&([A-Za-z])(acute|grave|circ|tilde|uml);/, &1, fn _, l, kind ->
        accent(l, kind)
      end)
    )
    |> then(&Regex.replace(~r/&#(\d+);/, &1, fn _, n -> <<String.to_integer(n)::utf8>> end))
    |> then(
      &Regex.replace(~r/&([A-Za-z]+);/, &1, fn whole, name ->
        Map.get(@entities, name, whole)
      end)
    )
  end

  @accents %{
    "acute" => ~w(á é í ó ú Á É Í Ó Ú),
    "grave" => ~w(à è ì ò ù À È Ì Ò Ù),
    "circ" => ~w(â ê î ô û Â Ê Î Ô Û),
    "tilde" => ~w(ã õ ñ Ã Õ Ñ),
    "uml" => ~w(ä ë ï ö ü Ä Ë Ï Ö Ü)
  }

  defp accent(letter, kind) do
    @accents
    |> Map.fetch!(kind)
    |> Enum.find(fn c ->
      String.normalize(c, :nfd) |> String.replace(~r/[\x{0300}-\x{036f}]/u, "") == letter
    end) || letter
  end

  defp rfc822_date(nil), do: nil

  defp rfc822_date(s) do
    case Regex.run(~r/(\d{1,2}) (\w{3}) (\d{4})/, s) do
      [_, d, m, y] ->
        mm = Enum.find_index(~w(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec), &(&1 == m)) + 1
        "#{y}-#{pad(mm)}-#{pad(String.to_integer(d))}"

      _ ->
        nil
    end
  end

  @pt_months ~w(janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro)

  # "… de 18 de novembro de 2026" -> {2026, 11, 18} (last date in the string wins)
  defp pt_date(title) do
    title
    |> String.downcase()
    |> then(&Regex.scan(~r/(\d{1,2}) de (\p{L}+) de (\d{4})/u, &1))
    |> List.last()
    |> case do
      [_, d, m, y] ->
        case Enum.find_index(@pt_months, &(&1 == m)) do
          nil -> nil
          i -> {String.to_integer(y), i + 1, String.to_integer(d)}
        end

      _ ->
        nil
    end
  end

  defp to_iso(nil), do: nil
  defp to_iso({y, m, d}), do: "#{y}-#{pad(m)}-#{pad(d)}"
  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
