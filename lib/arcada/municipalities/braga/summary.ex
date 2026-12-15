defmodule Arcada.Municipalities.Braga.Summary do
  @moduledoc "LLM summary of one Braga item: plain-language text plus a relevance triage."
  use Ecto.Schema
  import Ecto.Changeset

  alias Arcada.Municipalities.Braga.Item

  @relevance ~w(alta media baixa)

  schema "municipalities_braga_summaries" do
    belongs_to :item, Item
    field :headline, :string
    field :summary, :string
    field :relevance, :string
    field :category, :string
    field :key_date, :string
    field :routine, :boolean, default: false
    field :model, :string
    field :prompt_version, :string
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :cost_usd, :decimal
    field :generated_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  def relevances, do: @relevance

  @fields ~w(item_id headline summary relevance category key_date routine model prompt_version
             input_tokens output_tokens cost_usd generated_at)a

  def changeset(summary, attrs) do
    summary
    |> cast(attrs, @fields)
    |> validate_required([:item_id, :summary, :relevance])
    |> validate_inclusion(:relevance, @relevance)
    |> unique_constraint(:item_id)
  end
end
