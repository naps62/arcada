defmodule Arcada.Municipalities.Braga.Digest do
  @moduledoc """
  The daily Braga post for one publication date. `sections` is a list of
  `%{"title" => _, "entries" => [%{"text" => _, "item_ids" => [_]}]}`; every
  entry points back at the items it was built from. `status` is `"ready"` or
  `"empty"` (nothing worth posting that day).
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "municipalities_braga_digests" do
    field :date, :date
    field :status, :string
    field :title, :string
    field :intro, :string
    field :sections, {:array, :map}, default: []
    field :item_ids, {:array, :integer}, default: []
    field :omitted_item_ids, {:array, :integer}, default: []
    field :model, :string
    field :prompt_version, :string
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :cost_usd, :decimal
    field :generated_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @fields ~w(date status title intro sections item_ids omitted_item_ids model prompt_version
             input_tokens output_tokens cost_usd generated_at)a

  def changeset(digest, attrs) do
    digest
    |> cast(attrs, @fields)
    |> validate_required([:date, :status])
    |> validate_inclusion(:status, ~w(ready empty))
    |> unique_constraint(:date)
  end
end
