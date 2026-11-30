defmodule ArtsyNeighbor.TextLengthsTest do
  @moduledoc """
  Too-long text must be refused by the changeset, with an error on the
  form, never reach the database (audit C-4).

  Most text columns hold at most 255 characters: a longer value made
  the save raise `Postgrex.Error`, so the page crashed and the person
  lost what they had typed. The other text columns have no limit, but a
  page shouldn't be megabytes long either.

  The first test goes through every changeset that takes what people
  type, puts very long text into *every* text field of its schema, and
  expects an error on each field the changeset takes. A text field
  added later is checked the same way without changing this test. A
  new changeset for a form needs a line in `changesets/0`.
  """

  use ArtsyNeighbor.DataCase, async: true

  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Categories.Category
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Orders.Order
  alias ArtsyNeighbor.Orders.OrderItem
  alias ArtsyNeighbor.Products.Product
  alias ArtsyNeighbor.Products.ProductCollection
  alias ArtsyNeighbor.Reviews.BuyerReview
  alias ArtsyNeighbor.Reviews.Flag
  alias ArtsyNeighbor.Reviews.ProductReview
  alias ArtsyNeighbor.Reviews.VendorReview

  # Longer than every limit in the app (the longest is 4000).
  @too_long String.duplicate("a", 5000)

  # {name, function from attrs to changeset, fields the server fills in
  # itself (never from a form), so they need no check}. A function, not
  # a module attribute, because an attribute can't hold `fn`s.
  defp changesets do
    [
      {"Artist.registration_changeset",
       fn attrs -> Artist.registration_changeset(%Artist{}, attrs) end, []},
      {"Artist.activation_changeset",
       fn attrs -> Artist.activation_changeset(%Artist{}, attrs) end, []},
      {"Artist.admin_changeset", fn attrs -> Artist.admin_changeset(%Artist{}, attrs) end, []},
      {"Artist.pickup_defaults_changeset",
       fn attrs -> Artist.pickup_defaults_changeset(%Artist{}, attrs) end, []},
      {"Product.changeset", fn attrs -> Product.changeset(%Product{artist_id: 1}, attrs) end, []},
      {"Product.admin_changeset", fn attrs -> Product.admin_changeset(%Product{}, attrs) end, []},
      {"ProductCollection.changeset",
       fn attrs ->
         ProductCollection.changeset(%ProductCollection{artist_id: 1, position: 1}, attrs)
       end, []},
      {"Category.changeset", fn attrs -> Category.changeset(%Category{}, attrs) end, []},
      {"User.registration_changeset",
       fn attrs -> User.registration_changeset(%User{}, attrs, validate_unique: false) end, []},
      # The buyer's and vendor's emails and the artist's name are copied
      # from the user and the profile, which have their own limits; the
      # token is made by the server.
      {"Order.changeset", fn attrs -> Order.changeset(%Order{}, attrs) end,
       [:complete_token, :buyer_email, :vendor_email, :artist_name]},
      # The title is copied from the product (at most 100); the return
      # policy is a fixed sentence.
      {"OrderItem.changeset", fn attrs -> OrderItem.changeset(%OrderItem{}, attrs) end,
       [:product_title, :return_policy_snapshot]},
      {"VendorReview.changeset", fn attrs -> VendorReview.changeset(%VendorReview{}, attrs) end,
       []},
      {"BuyerReview.changeset", fn attrs -> BuyerReview.changeset(%BuyerReview{}, attrs) end, []},
      {"ProductReview.changeset",
       fn attrs -> ProductReview.changeset(%ProductReview{}, attrs) end, []},
      {"Flag.changeset", fn attrs -> Flag.changeset(%Flag{}, attrs) end, []},
      {"ConversationEvent.message_changeset",
       fn attrs -> ConversationEvent.message_changeset(%ConversationEvent{}, attrs) end, []}
    ]
  end

  test "every text field people type refuses text that is too long" do
    for {name, make_changeset, filled_by_server} <- changesets() do
      changeset = make_changeset.(too_long_attrs(make_changeset.(%{}).data))

      # The text fields this changeset takes, less those the server fills.
      checked = Map.keys(changeset.changes) -- filled_by_server
      text_fields = text_fields(changeset.data)

      for field <- checked, field in text_fields do
        assert Keyword.has_key?(changeset.errors, field),
               "#{name} takes too-long text in #{inspect(field)} without an error"
      end
    end
  end

  # Every text field of the schema, filled with too-long text (a list
  # with one too-long entry for a list of texts, like mediums).
  defp too_long_attrs(struct) do
    for field <- text_fields(struct), into: %{} do
      case struct.__struct__.__schema__(:type, field) do
        {:array, :string} -> {field, [@too_long]}
        :string -> {field, @too_long}
      end
    end
  end

  test "every short-text field counts as the database does" do
    # A varchar(255) column counts code points, and an emoji like 👨‍👩‍👧‍👦
    # is one letter on screen but 7 code points. So each short-text
    # field gets emoji that are one code point over its column's size,
    # yet only about a seventh of that in letters. A limit counted in
    # letters lets them through, and the save crashes.
    for {name, make_changeset, filled_by_server} <- changesets() do
      column_sizes = varchar_column_sizes(make_changeset.(%{}).data)

      attrs =
        for {field, size} <- column_sizes, into: %{} do
          {field, emoji_text(size + 1)}
        end

      changeset = make_changeset.(attrs)
      checked = Map.keys(changeset.changes) -- filled_by_server

      for field <- checked, Map.has_key?(column_sizes, field) do
        assert Keyword.has_key?(changeset.errors, field),
               "#{name} lets #{inspect(field)} through with more code points than its column holds"
      end
    end
  end

  # %{field => size} for the schema's fields stored in a varchar(size)
  # column, as the database itself says.
  defp varchar_column_sizes(struct) do
    schema = struct.__struct__

    %{rows: rows} =
      Repo.query!(
        """
        SELECT column_name, character_maximum_length
        FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = $1
          AND data_type = 'character varying'
        """,
        [schema.__schema__(:source)]
      )

    sizes_by_column = Map.new(rows, fn [column, size] -> {column, size} end)

    for field <- text_fields(struct),
        size = sizes_by_column[to_string(schema.__schema__(:field_source, field))],
        size != nil,
        into: %{} do
      {field, size}
    end
  end

  # Text of at least `code_points` code points, made of family emoji
  # (7 code points each).
  defp emoji_text(code_points) do
    family = "👨‍👩‍👧‍👦"
    String.duplicate(family, div(code_points, 7) + 1)
  end

  defp text_fields(struct) do
    schema = struct.__struct__

    Enum.filter(schema.__schema__(:fields), fn field ->
      schema.__schema__(:type, field) in [:string, {:array, :string}]
    end)
  end

  describe "artist mediums and notes" do
    test "at most 20 mediums, each at most 50 characters" do
      twenty_one = Enum.map(1..21, fn n -> "Medium #{n}" end)
      changeset = Artist.activation_changeset(%Artist{}, %{medium: twenty_one})
      assert "can list at most 20 mediums" in errors_on(changeset).medium

      changeset =
        Artist.activation_changeset(%Artist{}, %{medium: ["Oil", String.duplicate("b", 51)]})

      assert "each medium can be at most 50 characters" in errors_on(changeset).medium

      # 8 family emoji: 8 letters on screen, but 56 code points.
      changeset = Artist.activation_changeset(%Artist{}, %{medium: [emoji_text(50)]})
      assert "each medium can be at most 50 characters" in errors_on(changeset).medium

      changeset = Artist.activation_changeset(%Artist{}, %{medium: ["Oil", "Watercolour"]})
      refute Map.has_key?(errors_on(changeset), :medium)
    end

    test "a saved pick-up note from the Schedule Pick-up form is at most 500 characters" do
      changeset =
        Artist.pickup_defaults_changeset(%Artist{}, %{
          delivery_info: %{"pickup" => String.duplicate("x", 501)}
        })

      assert "note for 'pickup' must be 500 characters or fewer" in errors_on(changeset).delivery_info
    end
  end

  describe "product numbers" do
    test "the price can be at most $50,000" do
      changeset = Product.changeset(%Product{artist_id: 1}, %{price: "50000.01"})
      assert "Price can be at most $50,000." in errors_on(changeset).price

      changeset = Product.changeset(%Product{artist_id: 1}, %{price: "50000"})
      refute Map.has_key?(errors_on(changeset), :price)
    end

    test "a width, length or height can be at most 10,000" do
      # Not a crash (Ecto already refuses numbers the database can't
      # hold), but "1e1000" was saved as it was.
      changeset = Product.changeset(%Product{artist_id: 1}, %{width: "1e1000", height: "10000"})
      assert "must be at most 10000" in errors_on(changeset).width
      refute Map.has_key?(errors_on(changeset), :height)
    end
  end

  describe "order amounts" do
    test "a total too large for the database is refused" do
      changeset =
        Order.changeset(%Order{}, %{subtotal: "99999999.99", total: "100000000.00"})

      assert "is too large" in errors_on(changeset).total
    end
  end
end
