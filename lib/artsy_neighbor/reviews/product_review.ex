defmodule ArtsyNeighbor.Reviews.ProductReview do
  use Ecto.Schema
  import Ecto.Changeset

  alias ArtsyNeighbor.TypedText

  schema "product_reviews" do
    field :stars, :integer
    field :body, :string
    field :submitted_at, :utc_datetime
    field :status, Ecto.Enum, values: [:active, :removed], default: :active
    field :status_changed_at, :utc_datetime
    # Deleted by an admin, not by its writer: it can't be written again
    # (Reviews.save_new_review/3). Set only by Reviews.soft_delete_*_review/2.
    field :removed_by_admin, :boolean, default: false

    belongs_to :order, ArtsyNeighbor.Orders.Order
    belongs_to :product, ArtsyNeighbor.Products.Product
    belongs_to :reviewer, ArtsyNeighbor.Accounts.User, foreign_key: :reviewer_id

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset for what the writer types: the stars and the text. Only
  these two are cast; who the review is by and about, and when it was
  submitted, are set by `ArtsyNeighbor.Reviews` on the struct, from the
  scope and the order, never from what a page sends.
  """
  def changeset(review, attrs) do
    review
    |> cast(attrs, [:stars, :body])
    |> TypedText.remove_null_characters()
    |> validate_required([:stars, :order_id, :product_id, :reviewer_id])
    |> validate_inclusion(:stars, 1..5, message: "must be between 1 and 5")
    |> validate_length(:body, max: 500)
    |> unique_constraint([:order_id, :product_id],
      message: "you have already reviewed this product for this order"
    )
  end

  @doc """
  Changeset for status-only updates (Reviews.soft_delete_product_review/2).
  Scoped to just :status so it never risks re-running the full validations
  above against fields that aren't changing.
  """
  def status_changeset(review, attrs) do
    review
    |> cast(attrs, [:status])
    |> validate_required([:status])
    |> maybe_set_status_changed_at()
  end

  defp maybe_set_status_changed_at(changeset) do
    if changed?(changeset, :status) do
      put_change(changeset, :status_changed_at, DateTime.utc_now() |> DateTime.truncate(:second))
    else
      changeset
    end
  end
end
