defmodule Arcada.Municipalities do
  @moduledoc """
  The registry of Portuguese municipalities and the subset Arcada follows.

  `all/0` is the 308 municipalities with their simplified CAOP map paths
  (`priv/municipalities/pt.json`, see the README there), loaded once at compile
  time. `followed/0` is the compile-time list of municipalities that have their
  own dataset and digests; today only Braga. Count, list and map fills derive
  from it.
  """

  @source Path.join([__DIR__, "..", "..", "priv", "municipalities", "pt.json"]) |> Path.expand()
  @external_resource @source

  @all @source |> File.read!() |> Jason.decode!(keys: :atoms)
  @by_slug Map.new(@all, &{&1.slug, &1})

  # slug, CAOP DICO code, and the module that serves its feed.
  @followed_defs [
    %{slug: "braga", dico: "0303", feed: Arcada.Municipalities.Braga.Feed}
  ]

  for f <- @followed_defs do
    case @by_slug[f.slug] do
      %{dico: dico} when dico == f.dico -> :ok
      _ -> raise "followed municipality #{f.slug} (#{f.dico}) is not in the registry"
    end
  end

  @doc "All 308 municipalities, sorted by name."
  def all, do: @all

  @doc "Total number of municipalities."
  def count, do: length(@all)

  @doc "The municipality for a slug, or nil."
  def get(slug), do: Map.get(@by_slug, slug)

  @doc "The followed municipalities: registry entry merged with `:feed` (the module serving its data)."
  def followed do
    for f <- @followed_defs, do: Map.put(@by_slug[f.slug], :feed, f.feed)
  end

  @doc "`{:ok, municipality}` for a followed slug, else `:error`."
  def fetch_followed(slug) do
    case Enum.find(followed(), &(&1.slug == slug)) do
      nil -> :error
      m -> {:ok, m}
    end
  end

  @doc "True when the municipality (or slug) is followed."
  def followed?(%{slug: slug}), do: followed?(slug)
  def followed?(slug) when is_binary(slug), do: Enum.any?(@followed_defs, &(&1.slug == slug))

  @doc "Lowercase and strip accents, for accent- and case-insensitive matching."
  def fold(text) when is_binary(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
  end

  @doc """
  Municipalities whose name contains `term` (accent- and case-insensitive).
  Followed first, then names starting with the term, then A–Z; at most `limit`.
  """
  def search(term, limit \\ 8) do
    case fold(String.trim(term)) do
      "" ->
        []

      f ->
        @all
        |> Enum.filter(&String.contains?(fold(&1.name), f))
        |> Enum.sort_by(fn m ->
          n = fold(m.name)
          {if(followed?(m), do: 0, else: 1), if(String.starts_with?(n, f), do: 0, else: 1), n}
        end)
        |> Enum.take(limit)
    end
  end

  @doc "Municipalities grouped by district, mainland districts A–Z, then Açores, then Madeira."
  def by_distrito do
    @all
    |> Enum.group_by(& &1.distrito)
    |> Enum.sort_by(fn {d, _} -> {d in ["Açores", "Madeira"], d == "Madeira", fold(d)} end)
  end

  @doc "`\"Distrito de Braga\"`, or just the region name for the islands."
  def distrito_label(%{region: "continente", distrito: d}), do: "Distrito de #{d}"
  def distrito_label(%{distrito: d}), do: d

  # ── Time (Europe/Lisbon without a tz database) ────────────────────────────

  @months ~w(janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro)
  @short_months ~w(jan fev mar abr mai jun jul ago set out nov dez)

  @doc """
  Shift a UTC datetime to Europe/Lisbon wall time (WET, WEST from the last Sunday
  of March 01:00 UTC to the last Sunday of October 01:00 UTC).
  """
  def to_lisbon(%DateTime{} = utc) do
    start = dst_switch(utc.year, 3)
    stop = dst_switch(utc.year, 10)

    if DateTime.compare(utc, start) != :lt and DateTime.compare(utc, stop) == :lt,
      do: DateTime.add(utc, 3600),
      else: utc
  end

  defp dst_switch(year, month) do
    last = Date.end_of_month(Date.new!(year, month, 1))
    sunday = Date.add(last, -rem(Date.day_of_week(last), 7))
    DateTime.new!(sunday, ~T[01:00:00], "Etc/UTC")
  end

  @doc "`19 de dezembro de 2026, 17h50` (Lisbon time)."
  def long_datetime(%DateTime{} = utc) do
    l = to_lisbon(utc)

    "#{l.day} de #{Enum.at(@months, l.month - 1)} de #{l.year}, #{l.hour}h#{pad(l.minute)}"
  end

  @doc "`19 dez` for a date or datetime (Lisbon time)."
  def short_date(%DateTime{} = utc), do: utc |> to_lisbon() |> DateTime.to_date() |> short_date()
  def short_date(%Date{} = d), do: "#{d.day} #{Enum.at(@short_months, d.month - 1)}"

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
