defmodule Arcada.Repo.Migrations.RenameBragaTables do
  use Ecto.Migration

  # Namespace the Braga dataset tables like their module
  # (Arcada.Municipalities.Braga). Indexes are renamed too so Ecto's derived
  # constraint names keep matching.
  def change do
    rename table(:braga_items), to: table(:municipalities_braga_items)
    rename table(:braga_source_runs), to: table(:municipalities_braga_source_runs)

    execute "ALTER SEQUENCE braga_items_id_seq RENAME TO municipalities_braga_items_id_seq",
            "ALTER SEQUENCE municipalities_braga_items_id_seq RENAME TO braga_items_id_seq"

    execute "ALTER SEQUENCE braga_source_runs_id_seq RENAME TO municipalities_braga_source_runs_id_seq",
            "ALTER SEQUENCE municipalities_braga_source_runs_id_seq RENAME TO braga_source_runs_id_seq"

    for {old, new} <- [
          {"braga_items_pkey", "municipalities_braga_items_pkey"},
          {"braga_items_source_external_id_index",
           "municipalities_braga_items_source_external_id_index"},
          {"braga_items_kind_published_at_index",
           "municipalities_braga_items_kind_published_at_index"},
          {"braga_items_published_at_index", "municipalities_braga_items_published_at_index"},
          {"braga_items_text_status_index", "municipalities_braga_items_text_status_index"},
          {"braga_source_runs_pkey", "municipalities_braga_source_runs_pkey"},
          {"braga_source_runs_source_index", "municipalities_braga_source_runs_source_index"}
        ] do
      execute "ALTER INDEX #{old} RENAME TO #{new}", "ALTER INDEX #{new} RENAME TO #{old}"
    end
  end
end
