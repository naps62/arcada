defmodule Arcada.MunicipalitiesTest do
  use ExUnit.Case, async: true

  alias Arcada.Municipalities

  test "registry has 308 unique municipalities with a map path each" do
    all = Municipalities.all()
    assert length(all) == 308
    assert all |> Enum.map(& &1.slug) |> Enum.uniq() |> length() == 308
    assert all |> Enum.map(& &1.dico) |> Enum.uniq() |> length() == 308
    assert Enum.all?(all, &(String.starts_with?(&1.d, "M") and is_number(&1.cx)))
    assert Enum.count(all, &(&1.region == "acores")) == 19
    assert Enum.count(all, &(&1.region == "madeira")) == 11
  end

  test "Braga is the only followed municipality" do
    assert [%{slug: "braga", dico: "0303", feed: Arcada.Municipalities.Braga.Feed}] =
             Municipalities.followed()

    assert Municipalities.followed?("braga")
    refute Municipalities.followed?("porto")
    assert :error = Municipalities.fetch_followed("porto")
  end

  test "search ignores accents and case, followed first, max 8" do
    assert [%{slug: "guimaraes"}] = Municipalities.search("guimaraes")
    assert [%{slug: "braga"} | _] = Municipalities.search("BRAG")
    assert length(Municipalities.search("a")) == 8
    assert Municipalities.search("  ") == []
    assert Municipalities.search("zzzz") == []
  end

  test "by_distrito lists the islands last" do
    districts = Municipalities.by_distrito() |> Enum.map(&elem(&1, 0))
    assert Enum.take(districts, -2) == ["Açores", "Madeira"]
    assert "Braga" in districts
  end

  test "Lisbon time follows summer and winter offsets" do
    assert Municipalities.long_datetime(~U[2026-12-19 17:50:00Z]) ==
             "19 de dezembro de 2026, 17h50"

    assert Municipalities.long_datetime(~U[2026-07-01 09:05:00Z]) == "1 de julho de 2026, 10h05"
    # DST starts on the last Sunday of March at 01:00 UTC (29 March 2026).
    assert Municipalities.long_datetime(~U[2026-03-29 00:59:00Z]) =~ "0h59"
    assert Municipalities.long_datetime(~U[2026-03-29 01:00:00Z]) =~ "2h00"
    assert Municipalities.short_date(~U[2026-12-19 17:50:00Z]) == "19 dez"
  end
end
