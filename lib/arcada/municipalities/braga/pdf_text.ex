defmodule Arcada.Municipalities.Braga.PdfText do
  @moduledoc """
  Text extraction for a downloaded Braga document.

  The Câmara "documents" are either a plain PDF or, for most atas, a ZIP of
  PDFs (the ata plus one file per agenda item). A ZIP is expanded and the text
  of every PDF inside is concatenated, each under a `===== name =====` header.
  Text that is only whitespace (scanned, image-only PDFs) is reported as
  `{:error, :empty}` so it is labelled instead of stored as blank text.

  `extract/2` takes the PDF-to-text function as a second argument so the ZIP
  handling can be tested without `pdftotext`.
  """

  @max_entry_bytes 60_000_000
  @max_text_chars 8_000_000

  @type result :: {:ok, String.t()} | {:error, :not_pdf | :empty | term()}

  @spec extract(Path.t(), (Path.t() -> {:ok, String.t()} | {:error, term()})) :: result
  def extract(path, pdf_fun) do
    case File.open(path, [:read, :binary], &IO.binread(&1, 5)) do
      {:ok, "%PDF-"} -> path |> pdf_fun.() |> non_empty()
      {:ok, <<"PK", 3, 4, _::binary>>} -> zip(path, pdf_fun)
      {:ok, _} -> {:error, :not_pdf}
      {:error, e} -> {:error, e}
    end
  end

  defp zip(path, pdf_fun) do
    with {:ok, handle} <- :zip.zip_open(String.to_charlist(path), [:memory]) do
      try do
        handle |> entries() |> collect(handle, pdf_fun) |> join()
      after
        :zip.zip_close(handle)
      end
    else
      _ -> {:error, :not_pdf}
    end
  end

  defp entries(handle) do
    {:ok, list} = :zip.zip_list_dir(handle)

    names =
      for {:zip_file, name, info, _, _, _} <- list,
          elem(info, 2) == :regular,
          elem(info, 1) <= @max_entry_bytes,
          name = to_string(name),
          name |> String.downcase() |> String.ends_with?(".pdf"),
          do: name

    Enum.sort_by(names, &natural_key/1)
  end

  # "2. x.pdf" before "10. x.pdf".
  defp natural_key(name) do
    case Integer.parse(Path.basename(name)) do
      {n, _} -> {n, name}
      :error -> {1_000_000, name}
    end
  end

  defp collect(names, handle, pdf_fun) do
    tmp = Path.join(System.tmp_dir!(), "braga_entry_#{System.unique_integer([:positive])}.pdf")

    try do
      names
      |> Enum.flat_map(fn name ->
        with {:ok, {_, bin}} <- :zip.zip_get(String.to_charlist(name), handle),
             true <- String.starts_with?(bin, "%PDF-"),
             :ok <- File.write(tmp, bin),
             {:ok, text} <- pdf_fun.(tmp),
             true <- String.trim(text) != "" do
          [{Path.basename(name), text}]
        else
          _ -> []
        end
      end)
    after
      File.rm(tmp)
    end
  end

  defp join([]), do: {:error, :empty}

  defp join(parts) do
    text =
      parts
      |> Enum.map_join("\n\n", fn {name, text} -> "===== #{name} =====\n" <> text end)
      |> String.slice(0, @max_text_chars)

    {:ok, text}
  end

  defp non_empty({:ok, text}) do
    if String.trim(text) == "", do: {:error, :empty}, else: {:ok, text}
  end

  defp non_empty(other), do: other
end
