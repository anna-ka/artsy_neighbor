defmodule ArtsyNeighbor.Products.Product do
  use Ecto.Schema
  import Ecto.Changeset

  alias ArtsyNeighbor.TypedText

  schema "products" do
    field :title, :string
    field :descr, :string
    field :details, :string
    field :price, :decimal

    field :width, :decimal
    field :length, :decimal
    field :height, :decimal
    field :units, :string, default: "cm"
    field :materials, :string

    field :position, :integer
    field :unique_work, :boolean, default: false
    # :draft — not finished yet (e.g. no photo); hidden from the public.
    # New products start here. Only Products.publish_product/2 makes a
    # product :available, and it refuses while it has no photos.
    field :status, Ecto.Enum,
      values: [:draft, :available, :unavailable, :archived],
      default: :draft

    belongs_to :category, ArtsyNeighbor.Categories.Category
    belongs_to :artist, ArtsyNeighbor.Artists.Artist
    belongs_to :collection, ArtsyNeighbor.Products.ProductCollection
    has_many :product_images, ArtsyNeighbor.Products.ProductImage
    has_many :product_options, ArtsyNeighbor.Products.ProductOption

    timestamps(type: :utc_datetime)
  end

  # The longest each text field may be, in characters (audit C-4: the
  # title column holds at most 255, and a longer value would crash the
  # save; the others keep a work's page from becoming very long). The
  # product forms use these for `maxlength` (max_length/1).
  @max_lengths %{
    title: 100,
    descr: 2000,
    details: 4000,
    materials: 500
  }

  # The highest price a work may have, in dollars (decided 2026-11-27),
  # and the same written for people. The column itself would take up to
  # 99,999,999.99; above that the save crashed.
  @max_price 50_000
  @max_price_text "$50,000"

  # The largest width, length or height, in the work's units (cm or in).
  # Only so that a number like 1e1000 isn't saved as it is.
  @max_dimension 10_000

  @doc """
  The longest the text field `field` may be, in characters. For the
  forms' `maxlength`.
  """
  def max_length(field), do: Map.fetch!(@max_lengths, field)

  @doc "The highest price a work may have, in dollars."
  def max_price, do: @max_price

  @doc false
  def changeset(product, attrs) do
    product
    |> cast(attrs, [
      :title,
      :descr,
      :details,
      :price,
      # Not :artist_id: the owner is set on the struct by the server
      # (Products.create_product/2), or by admin_changeset/2 for the
      # admin form, which picks it on purpose (audit S-3).
      :category_id,
      :collection_id,
      # Not :position: the order of works changes only through
      # Products.swap_product_positions/3 (position_changeset/2).
      :width,
      :length,
      :height,
      :units,
      :materials,
      :unique_work
      # Not :status: the forms send their fields straight here, so a
      # hand-made request could otherwise set any status. Status changes
      # only through Products.publish_product/2, soft_delete_product/2,
      # restore_product/2 and delete_product_image/2, which apply the
      # rules (see status_changeset/2).
    ])
    |> TypedText.remove_null_characters()
    |> validate_required([:title, :descr, :details, :price, :artist_id, :category_id])
    # The title column holds at most 255 characters. Counted in code
    # points, as Postgres counts: one emoji like a family or a flag is a
    # single letter on screen but several code points.
    |> validate_length(:title,
      min: 3,
      max: @max_lengths.title,
      count: :codepoints,
      min_message: "Title must be at least 3 characters long.",
      max_message: "Title must be at most #{@max_lengths.title} characters long."
    )
    |> validate_length(:descr,
      min: 10,
      max: @max_lengths.descr,
      min_message: "Description must be at least 10 characters long.",
      max_message: "Description must be at most #{@max_lengths.descr} characters long."
    )
    |> validate_length(:details, max: @max_lengths.details)
    |> validate_length(:materials, max: @max_lengths.materials)
    |> validate_number(:price, greater_than: 0, message: "Price must be greater than zero.")
    |> validate_number(:price,
      less_than_or_equal_to: @max_price,
      message: "Price can be at most #{@max_price_text}."
    )
    |> validate_inclusion(:units, ["cm", "in"])
    |> validate_dimension(:width)
    |> validate_dimension(:length)
    |> validate_dimension(:height)
  end

  defp validate_dimension(changeset, field) do
    changeset
    |> validate_number(field, greater_than: 0)
    |> validate_number(field,
      less_than_or_equal_to: @max_dimension,
      message: "must be at most #{@max_dimension}"
    )
  end

  @doc """
  Like `changeset/2`, but also takes the owner (`artist_id`) from
  `attrs`. Only for the admin product form, which picks the artist on
  purpose, through `ArtsyNeighbor.Admin.AdminProducts`. Never use it
  with a vendor's form params (audit S-3).
  """
  def admin_changeset(product, attrs) do
    # artist_id is cast first, so that changeset/2's validate_required
    # sees it.
    product
    |> cast(attrs, [:artist_id])
    |> changeset(attrs)
    |> assoc_constraint(:artist)
  end

  @doc """
  Changeset for status-only updates (e.g. Products.soft_delete_product/2). Scoped
  to just :status so archiving/restoring a product never risks re-running
  the full-profile validations above against fields that aren't changing.
  """
  def status_changeset(product, attrs) do
    product
    |> cast(attrs, [:status])
    |> validate_required([:status])
  end

  @doc """
  Changes only the position, for reordering works on the vendor
  dashboard (`Products.swap_product_positions/3`).
  """
  def position_changeset(product, attrs) do
    cast(product, attrs, [:position])
  end
end
