defmodule Arcada.Repo.Migrations.CreateBragaTables do
  use Ecto.Migration

  def change do
    # Braga municipality dataset (Arcada.Municipalities.Braga). Separate from the
    # DRE register on purpose: nothing here is shown on a public page yet.
    create table(:braga_items) do
      add :source, :string, null: false
      add :external_id, :string, null: false
      add :kind, :string
      add :number, :string
      add :title, :text
      add :summary, :text
      add :published_at, :date
      add :source_url, :text
      add :pdf_url, :text
      # Source-specific extras (emissor, in-force range, WP categories, PDF links…).
      add :metadata, :map, null: false, default: %{}
      # Full document text (pdftotext) once fetched; text_status records why not.
      add :raw_text, :text
      add :text_status, :string
      add :text_attempts, :integer, null: false, default: 0
      add :text_fetched_at, :utc_datetime
      add :content_hash, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:braga_items, [:source, :external_id])
    create index(:braga_items, [:kind, :published_at])
    create index(:braga_items, [:published_at])
    # TextWorker scans rows that still need text.
    create index(:braga_items, [:text_status], where: "pdf_url IS NOT NULL AND raw_text IS NULL")

    create table(:braga_source_runs) do
      add :source, :string, null: false
      add :last_run_at, :utc_datetime
      add :last_success_at, :utc_datetime
      add :last_error, :text
      add :fetched, :integer, null: false, default: 0
      add :inserted, :integer, null: false, default: 0

      timestamps(type: :utc_datetime)
    end

    create unique_index(:braga_source_runs, [:source])
  end
end
