defmodule Arcada.Repo.Migrations.ResetBragaZipTextStatus do
  use Ecto.Migration

  # Before PdfText, ZIP bundles (most atas) were labelled `not_pdf` and files over
  # 30 MB `too_large`, and both were never retried. Make them pending again.
  def up do
    execute("""
    UPDATE municipalities_braga_items
       SET text_status = NULL, text_attempts = 0
     WHERE raw_text IS NULL AND text_status IN ('not_pdf', 'too_large')
    """)
  end

  def down, do: :ok
end
