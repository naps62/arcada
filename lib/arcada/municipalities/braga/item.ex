defmodule Arcada.Municipalities.Braga.Item do
  @moduledoc """
  One document or post from a Braga municipality source (DRE Série II act,
  edital, ata, regulamento, news item…). `{source, external_id}` is the
  idempotency key; see `Arcada.Municipalities.Braga.Sources` for the sources.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "municipalities_braga_items" do
    field :source, :string
    field :external_id, :string
    field :kind, :string
    field :number, :string
    field :title, :string
    field :summary, :string
    field :published_at, :date
    field :source_url, :string
    field :pdf_url, :string
    field :metadata, :map, default: %{}
    field :raw_text, :string
    field :text_status, :string
    field :text_attempts, :integer, default: 0
    field :text_fetched_at, :utc_datetime
    field :content_hash, :string

    timestamps(type: :utc_datetime)
  end

  @required ~w(source external_id)a
  @optional ~w(kind number title summary published_at source_url pdf_url metadata
               raw_text text_status text_attempts text_fetched_at content_hash)a

  def changeset(item, attrs) do
    item
    |> cast(attrs, @required ++ @optional)
    |> validate_required(@required)
    |> unique_constraint([:source, :external_id])
  end

  @doc "Fields a re-ingest may overwrite. Text columns are owned by `TextWorker`."
  def refreshable_fields,
    do: ~w(kind number title summary published_at source_url pdf_url metadata content_hash)a
end
