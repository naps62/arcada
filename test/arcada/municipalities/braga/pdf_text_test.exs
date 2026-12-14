defmodule Arcada.Municipalities.Braga.PdfTextTest do
  use ExUnit.Case, async: true

  alias Arcada.Municipalities.Braga.PdfText

  @moduletag :tmp_dir

  # Stand-in for pdftotext: the "PDF" body after the magic is its text.
  defp fake(path) do
    {:ok, "%PDF-" <> text} = File.read(path)
    {:ok, text}
  end

  defp zip!(dir, files) do
    path = Path.join(dir, "bundle.zip")

    {:ok, _} =
      :zip.create(
        String.to_charlist(path),
        for({n, b} <- files, do: {String.to_charlist(n), b})
      )

    path
  end

  test "reads a plain PDF", %{tmp_dir: dir} do
    path = Path.join(dir, "a.pdf")
    File.write!(path, "%PDF-hello")
    assert {:ok, "hello"} = PdfText.extract(path, &fake/1)
  end

  test "whitespace-only PDF is :empty", %{tmp_dir: dir} do
    path = Path.join(dir, "a.pdf")
    File.write!(path, "%PDF- \n\f")
    assert {:error, :empty} = PdfText.extract(path, &fake/1)
  end

  test "non-PDF, non-ZIP content is :not_pdf", %{tmp_dir: dir} do
    path = Path.join(dir, "a.bin")
    File.write!(path, "<html>nope</html>")
    assert {:error, :not_pdf} = PdfText.extract(path, &fake/1)
  end

  test "concatenates PDFs of a ZIP in natural order, skipping other entries", %{tmp_dir: dir} do
    path =
      zip!(dir, [
        {"10. last.pdf", "%PDF-ten"},
        {"2. second.pdf", "%PDF-two"},
        {"1. ata.PDF", "%PDF-one"},
        {"notes.txt", "ignored"},
        {"fake.pdf", "not really a pdf"}
      ])

    assert {:ok, text} = PdfText.extract(path, &fake/1)
    refute text =~ "ignored"
    refute text =~ "not really"
    assert [_, "one", "two", "ten"] = Regex.split(~r/\n*===== [^=]+ =====\n/, text)
  end

  test "ZIP without extractable PDFs is :empty", %{tmp_dir: dir} do
    path = zip!(dir, [{"a.pdf", "%PDF-  "}, {"b.txt", "x"}])
    assert {:error, :empty} = PdfText.extract(path, &fake/1)
  end

  test "a corrupt ZIP is :not_pdf", %{tmp_dir: dir} do
    path = Path.join(dir, "bad.zip")
    File.write!(path, <<"PK", 3, 4, "garbage">>)
    assert {:error, :not_pdf} = PdfText.extract(path, &fake/1)
  end
end
