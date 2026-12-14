defmodule Arcada.Municipalities.Braga.Sources do
  @moduledoc """
  Registry and dispatcher for the Braga municipality sources.

  Each source name maps to a fetcher returning `{:ok, [item_map]}`; item maps use
  the loose prototype shape (`source`, `external_id`, `kind`, `title`, `url`, …)
  that `Arcada.Municipalities.Braga.normalize/1` turns into `Item` attributes.

  Sources (name → what it reads):

    * `dre2`         — Diário da República Série II acts by "Município de Braga"
    * `news` / `agenda` — Câmara RSS feeds (legacy www)
    * `am`           — Assembleia Municipal WordPress REST
    * `atas` / `editais` / `regulamentos` — Câmara document listings (legacy www)
    * `codigo`       — Código Regulamentar versions (legacy www)

  Tests swap this module via `config :arcada, :braga_sources`.
  """

  alias Arcada.Municipalities.Braga.Sources.{Dre2, Web}

  @names ~w(dre2 news agenda am atas editais regulamentos codigo)

  def names, do: @names

  @doc """
  Fetch a source. `:max_pages` bounds paginated sources (recent items only by
  default; pass a large number to backfill).
  """
  def fetch(name, opts \\ [])

  def fetch("dre2", opts) do
    with {:ok, %{items: items}} <- Dre2.fetch(max_pages: pages(opts, 2)), do: {:ok, items}
  end

  def fetch("news", _opts), do: Web.news(1)
  def fetch("agenda", _opts), do: Web.news(2)
  def fetch("am", opts), do: Web.am_posts(pages(opts, 1))
  def fetch("atas", opts), do: Web.atas(pages(opts, 2))
  def fetch("editais", opts), do: Web.editais(pages(opts, 2))
  def fetch("regulamentos", opts), do: Web.regulamentos(pages(opts, 1))
  def fetch("codigo", _opts), do: Web.codigo_regulamentar()
  def fetch(other, _opts), do: {:error, {:unknown_source, other}}

  defp pages(opts, default), do: Keyword.get(opts, :max_pages, default)
end
