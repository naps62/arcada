defmodule Arcada.Municipalities.Braga.SourceRun do
  @moduledoc "Last-run bookkeeping for one Braga source (one row per source)."
  use Ecto.Schema

  schema "municipalities_braga_source_runs" do
    field :source, :string
    field :last_run_at, :utc_datetime
    field :last_success_at, :utc_datetime
    field :last_error, :string
    field :fetched, :integer, default: 0
    field :inserted, :integer, default: 0

    timestamps(type: :utc_datetime)
  end
end
