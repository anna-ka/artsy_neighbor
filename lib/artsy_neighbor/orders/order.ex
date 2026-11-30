defmodule ArtsyNeighbor.Orders.Order do
  use Ecto.Schema
  import Ecto.Changeset

  alias ArtsyNeighbor.TypedText

  schema "orders" do
    field :status, Ecto.Enum,
      values: [:requested, :confirmed, :completed, :cancelled, :refunded],
      default: :requested

    field :delivery_method, Ecto.Enum, values: [:pickup, :delivery], default: :pickup
    field :delivery_address, :string
    field :subtotal, :decimal
    field :platform_fee, :decimal
    field :total, :decimal
    field :complete_token, :string
    field :complete_token_at, :utc_datetime

    field :pickup_date, :string
    field :pickup_time, :string
    field :pickup_address, :string
    field :pickup_instructions, :string
    field :pickup_scheduled_at, :utc_datetime

    field :completed_at, :utc_datetime

    field :buyer_email, :string
    field :vendor_email, :string
    field :artist_name, :string

    belongs_to :conversation, ArtsyNeighbor.Conversations.Conversation
    belongs_to :buyer, ArtsyNeighbor.Accounts.User, foreign_key: :buyer_id
    belongs_to :artist, ArtsyNeighbor.Artists.Artist, foreign_key: :artist_id

    has_many :items, ArtsyNeighbor.Orders.OrderItem
    has_many :events, ArtsyNeighbor.Conversations.ConversationEvent

    timestamps(type: :utc_datetime)
  end

  # The longest each pick-up detail may be, in characters. The vendor
  # types these in the Schedule Pick-up form (ConversationLive.Show),
  # which uses them for `maxlength` (max_length/1). Without the check a
  # longer value crashed the save (audit C-4). The instructions are a
  # text column; 500 matches the vendor's saved pick-up note
  # (Artist's delivery_info), which the form can fill them from and save
  # them as.
  @max_lengths %{
    pickup_date: 100,
    pickup_time: 100,
    pickup_address: 255,
    pickup_instructions: 500,
    delivery_address: 255
  }

  # The money columns are numeric(10,2): at most 99,999,999.99. A larger
  # total would crash the save, so it is refused instead. Prices are
  # capped (Product.max_price/0) and so are quantities
  # (OrderItem.max_quantity/0), but not the number of items.
  @max_amount 100_000_000

  @doc """
  The longest the pick-up detail `field` may be, in characters. For the
  Schedule Pick-up form's `maxlength`.
  """
  def max_length(field), do: Map.fetch!(@max_lengths, field)

  @doc false
  def changeset(order, attrs) do
    order
    |> cast(attrs, [
      :status,
      :delivery_method,
      :delivery_address,
      :subtotal,
      :platform_fee,
      :total,
      :complete_token,
      :complete_token_at,
      :pickup_date,
      :pickup_time,
      :pickup_address,
      :pickup_instructions,
      :pickup_scheduled_at,
      :conversation_id,
      :buyer_id,
      :artist_id,
      :completed_at,
      :buyer_email,
      :vendor_email,
      :artist_name
    ])
    |> TypedText.remove_null_characters()
    |> validate_required([:status, :delivery_method, :conversation_id, :buyer_id, :artist_id])
    |> validate_max_lengths()
    |> validate_number(:subtotal, less_than: @max_amount, message: "is too large")
    |> validate_number(:total, less_than: @max_amount, message: "is too large")
  end

  # Checks every field in @max_lengths that is being changed.
  # Counted in code points, as Postgres counts: one emoji like a family
  # or a flag is a single letter on screen but several code points.
  defp validate_max_lengths(changeset) do
    Enum.reduce(@max_lengths, changeset, fn {field, max}, acc ->
      validate_length(acc, field, max: max, count: :codepoints)
    end)
  end
end
