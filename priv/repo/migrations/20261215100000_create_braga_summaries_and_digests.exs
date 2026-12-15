defmodule Arcada.Repo.Migrations.CreateBragaSummariesAndDigests do
  use Ecto.Migration

  def change do
    # One LLM summary per Braga item (regenerated in place).
    create table(:municipalities_braga_summaries) do
      add :item_id, references(:municipalities_braga_items, on_delete: :delete_all), null: false
      add :headline, :text
      add :summary, :text, null: false
      add :relevance, :string, null: false
      add :category, :string
      add :key_date, :string
      add :routine, :boolean, null: false, default: false
      add :model, :string
      add :prompt_version, :string
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :cost_usd, :decimal
      add :generated_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:municipalities_braga_summaries, [:item_id])
    create index(:municipalities_braga_summaries, [:relevance])

    # One daily post per publication date, built from that day's item summaries.
    create table(:municipalities_braga_digests) do
      add :date, :date, null: false
      add :status, :string, null: false
      add :title, :text
      add :intro, :text
      add :sections, {:array, :map}, null: false, default: []
      add :item_ids, {:array, :integer}, null: false, default: []
      add :omitted_item_ids, {:array, :integer}, null: false, default: []
      add :model, :string
      add :prompt_version, :string
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :cost_usd, :decimal
      add :generated_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:municipalities_braga_digests, [:date])
  end
end
