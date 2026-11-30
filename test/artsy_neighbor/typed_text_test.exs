defmodule ArtsyNeighbor.TypedTextTest do
  @moduledoc """
  Text people type, as every changeset that takes it must handle it.
  (Called text_lengths_test.exs until null characters were added.)

  **Lengths (audit C-4).** Too-long text must be refused by the
  changeset, with an error on the form, never reach the database.

  Most text columns hold at most 255 characters: a longer value made
  the save raise `Postgrex.Error`, so the page crashed and the person
  lost what they had typed. The other text columns have no limit, but a
  page shouldn't be megabytes long either.

  The first test goes through every changeset that takes what people
  type, puts very long text into *every* text field of its schema, and
  expects an error on each field the changeset takes. A text field
  added later is checked the same way without changing this test. A
  new changeset for a form needs a line in `changesets/0`.

  **Null characters (2026-11-30).** Postgres refuses the null character
  in text, so saving text with one raised `Postgrex.Error` and the page
  crashed. A keyboard can't type it, but a hand-made event can send it.
  Every changeset takes it out (`ArtsyNeighbor.TypedText`); the null
  character test goes through the same list and puts one into every
  text field (plain text, lists of texts and maps of texts).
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
      {"User.email_changeset",
       fn attrs -> User.email_changeset(%User{}, attrs, validate_unique: false) end, []},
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

  # Changesets the server fills, so not in changesets/0, but with text
  # people typed inside: a pick-up's event body holds the address and
  # instructions the vendor typed. Checked for null characters only.
  defp server_changesets_with_typed_text do
    [
      {"ConversationEvent.status_change_changeset",
       fn attrs ->
         ConversationEvent.status_change_changeset(%ConversationEvent{}, attrs)
       end, []}
    ]
  end

  test "every text field people type loses its null characters" do
    for {name, make_changeset, _filled_by_server} <-
          changesets() ++ server_changesets_with_typed_text() do
      struct = make_changeset.(%{}).data
      changeset = make_changeset.(null_character_attrs(struct))

      fields =
        Enum.filter(typed_fields(struct), fn field -> Map.has_key?(changeset.changes, field) end)

      # Each changeset takes at least one of them, so the test can't pass
      # by checking nothing.
      assert fields != [], "#{name} took none of the text fields"

      for field <- fields do
        assert changeset.changes[field] == without_null(null_character_value(struct, field)),
               "#{name} keeps a null character in #{inspect(field)}"
      end
    end
  end

  # "a\0b" in every text field: in a list for a list of texts, as a
  # value for a map of texts.
  defp null_character_attrs(struct) do
    for field <- typed_fields(struct), into: %{} do
      {field, null_character_value(struct, field)}
    end
  end

  defp null_character_value(struct, field) do
    text = "a" <> <<0>> <> "b"

    case struct.__struct__.__schema__(:type, field) do
      :string -> text
      {:array, :string} -> [text]
      :map -> %{"pickup" => text}
    end
  end

  # The same value as expected after the changeset: "ab".
  defp without_null(text) when is_binary(text), do: String.replace(text, <<0>>, "")

  defp without_null(list) when is_list(list),
    do: Enum.map(list, fn item -> without_null(item) end)

  defp without_null(map) when is_map(map) do
    Map.new(map, fn {key, value} -> {key, without_null(value)} end)
  end

  # The text fields and the maps of texts (like delivery_info).
  defp typed_fields(struct) do
    schema = struct.__struct__

    maps =
      Enum.filter(schema.__schema__(:fields), fn field ->
        schema.__schema__(:type, field) == :map
      end)

    text_fields(struct) ++ maps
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

  describe "remove_null_characters/1" do
    alias ArtsyNeighbor.TypedText

    test "text that is only null characters (or spaces) becomes nil, as an empty box does" do
      for only_null <- [<<0>>, <<0, 0>>, " " <> <<0>> <> " "] do
        changeset = VendorReview.changeset(%VendorReview{}, %{body: only_null})
        assert Ecto.Changeset.get_field(changeset, :body) == nil
      end
    end

    test "an optional link left with only a null character isn't refused as a bad link" do
      changeset = Artist.registration_changeset(%Artist{}, %{homepage: <<0>>})
      refute Keyword.has_key?(changeset.errors, :homepage)
      assert Ecto.Changeset.get_field(changeset, :homepage) == nil
    end

    test "a required field left with only a null character is blank" do
      changeset = Flag.changeset(%Flag{}, %{reason: <<0>>})
      assert "can't be blank" in errors_on(changeset).reason
    end

    test "a map's keys lose their null characters too" do
      changeset =
        Artist.pickup_defaults_changeset(%Artist{}, %{
          delivery_info: %{("pick" <> <<0>> <> "up") => "Side door"}
        })

      assert Ecto.Changeset.get_change(changeset, :delivery_info) == %{"pickup" => "Side door"}
    end

    test "only fields whose type is text are changed" do
      # A field of raw bytes keeps its zero bytes; a text field next to
      # it loses them.
      types = %{name: :string, digest: :binary}
      bytes = <<1, 0, 2>>

      changeset =
        {%{}, types}
        |> Ecto.Changeset.cast(%{name: "a" <> <<0>> <> "b", digest: bytes}, [:name, :digest])
        |> TypedText.remove_null_characters()

      assert changeset.changes == %{name: "ab", digest: bytes}
    end
  end

  # The places that didn't go through Params.form_fields/1 before (the
  # pages' forms already took null characters out): a message, a review
  # and a report reason. Each used to make the save crash.
  describe "saving text with a null character" do
    import ArtsyNeighbor.AccountsFixtures, only: [user_fixture: 0]
    import ArtsyNeighbor.ArtistsFixtures, only: [artist_fixture: 0]
    import ArtsyNeighbor.OrdersFixtures, only: [order_fixture: 1, complete_order: 2]

    alias ArtsyNeighbor.Conversations
    alias ArtsyNeighbor.Reviews

    @with_null "Thank" <> <<0>> <> " you"

    test "a message" do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      # As the conversation page has it: with its artist.
      conversation = Repo.preload(conversation, :artist)

      assert {:ok, event} =
               Conversations.create_message_event(conversation, buyer.id, :buyer, @with_null)

      assert Repo.get!(ConversationEvent, event.id).body == "Thank you"
    end

    test "a review" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      assert {:ok, review} =
               Reviews.create_vendor_review(%{
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 artist_id: artist.id,
                 stars: 5,
                 body: @with_null
               })

      assert Repo.get!(VendorReview, review.id).body == "Thank you"
    end

    test "a report's reason" do
      reporter = user_fixture()
      artist = artist_fixture()

      assert {:ok, flag} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: "Never" <> <<0>> <> " showed up for the pick-up.",
                 reporter_id: reporter.id
               })

      assert Repo.get!(Flag, flag.id).reason == "Never showed up for the pick-up."
    end
  end
end
