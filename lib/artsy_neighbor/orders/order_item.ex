defmodule ArtsyNeighbor.Orders.OrderItem do
  use Ecto.Schema
  import Ecto.Changeset

  alias ArtsyNeighbor.TypedText

  schema "order_items" do
    field :quantity, :integer
    field :unit_price, :decimal
    field :product_title, :string
    field :return_policy_snapshot, :string
    field :selected_options, :map, default: %{}

    belongs_to :order, ArtsyNeighbor.Orders.Order

    belongs_to :product, ArtsyNeighbor.Products.Product

    timestamps(type: :utc_datetime)
  end

  # The most of one work a single order may hold (audit C-4: so a huge
  # quantity can't overflow the order's total). Checked by Orders where
  # a quantity goes up (create_order, the "+" button, adding the same
  # work again), not in changeset/2: every change to an order saves all
  # its items again, and an item saved with more before this limit
  # existed must not block the order (it can still go down).
  @max_quantity 99

  @doc "The most of one work a single order may hold."
  def max_quantity, do: @max_quantity

  @doc false
  def changeset(order_item, attrs) do
    order_item
    |> cast(attrs, [
      :order_id,
      :product_id,
      :quantity,
      :unit_price,
      :product_title,
      :return_policy_snapshot,
      :selected_options
    ])
    |> TypedText.remove_null_characters()
    |> validate_required([:order_id, :product_id, :quantity, :unit_price, :product_title])
    |> validate_number(:quantity, greater_than: 0)
  end
end
