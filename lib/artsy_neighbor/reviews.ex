defmodule ArtsyNeighbor.Reviews do
  import Ecto.Query, warn: false
  alias ArtsyNeighbor.Repo

  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.HardDelete
  alias ArtsyNeighbor.Reviews.VendorReview
  alias ArtsyNeighbor.Reviews.BuyerReview
  alias ArtsyNeighbor.Reviews.ProductReview
  alias ArtsyNeighbor.Reviews.Flag

  # The two time limits of reviews (see "Windows" near the end):
  #
  #   * the review window: for this many days after an order is
  #     completed, its buyer and vendor can write their reviews of it.
  #     For the same days the reviews stay hidden from the public unless
  #     both sides have written one ("blind" reviews: neither writes
  #     after reading the other's).
  #   * the edit window: for this many days after a review is
  #     submitted, its writer can change or delete it (also after the
  #     review window has closed).
  @review_window_days 14
  @edit_window_days 30

  @seconds_in_a_day 24 * 60 * 60

  # ---------------------------------------------------------------------------
  # Create
  # ---------------------------------------------------------------------------

  @doc """
  Creates a vendor review — or, if the buyer previously soft-deleted their
  review of this order (status: :removed), revives that row instead of
  inserting a new one. Reviving in place (rather than inserting) is required
  because the row still occupies the order's unique_constraint(:order_id)
  slot; it also preserves the flag-cleanup/history tie to the original row.
  """
  def create_vendor_review(attrs) do
    lookup = [order_id: Map.get(attrs, :order_id)]
    create_or_revive_review(VendorReview, lookup, attrs)
  end

  @doc """
  Creates a buyer review — or revives a previously soft-deleted one for this
  order. See create_vendor_review/1 for why revive-in-place is necessary.

  Refused with {:error, :artist_removed} when the order's artist profile
  has been removed from the site: a removed artist can no longer write,
  change or delete a review of a buyer (audit S-8).
  """
  def create_buyer_review(attrs) do
    unless_order_artist_removed(Map.get(attrs, :order_id), fn ->
      lookup = [order_id: Map.get(attrs, :order_id)]
      create_or_revive_review(BuyerReview, lookup, attrs)
    end)
  end

  # Runs `change` (which returns {:ok, _} or {:error, _}) in a
  # transaction, unless the artist of the order with this id has had
  # their profile removed (Artists.soft_delete_artist/1):
  # {:error, :artist_removed}. The status is read from the database
  # with a shared lock held until `change` is saved
  # (Artists.removed_with_share_lock?/1), so a removal can't happen in
  # between. No order id: `change` runs (and fails on its own).
  defp unless_order_artist_removed(order_id, change) do
    Repo.transact(fn ->
      if Artists.removed_with_share_lock?(order_artist_id(order_id)) do
        {:error, :artist_removed}
      else
        change.()
      end
    end)
  end

  # The artist id of the order with this id, or nil.
  defp order_artist_id(nil), do: nil

  defp order_artist_id(order_id) do
    ArtsyNeighbor.Orders.Order
    |> where([o], o.id == ^order_id)
    |> select([o], o.artist_id)
    |> Repo.one()
  end

  @doc """
  Creates a product review — or revives a previously soft-deleted one for
  this order+product pair. See create_vendor_review/1 for why revive-in-place
  is necessary.
  """
  def create_product_review(attrs) do
    lookup = [order_id: Map.get(attrs, :order_id), product_id: Map.get(attrs, :product_id)]
    create_or_revive_review(ProductReview, lookup, attrs)
  end

  # Shared by create_vendor_review/1, create_buyer_review/1, and
  # create_product_review/1.
  #
  # `lookup` is a keyword list of the field(s) that uniquely identify "the
  # same review" for this schema — just order_id for a vendor/buyer review,
  # or order_id + product_id for a product review (one order can have
  # several product reviews). Each caller above builds its own `lookup`, so
  # this function doesn't need to know which fields matter for which schema.
  #
  # We use `lookup` to search for a previously soft-deleted row (status:
  # :removed) with those same values. If one exists, we update it back to
  # :active with the new content instead of inserting a fresh row — the old
  # row still occupies that unique slot in the database, so a plain insert
  # would fail.
  defp create_or_revive_review(schema, lookup, attrs) do
    attrs = Map.put(attrs, :submitted_at, DateTime.utc_now() |> DateTime.truncate(:second))

    lookup_is_complete? =
      Enum.all?(lookup, fn {_field, value} -> not is_nil(value) end)

    removed_review =
      if lookup_is_complete? do
        Repo.get_by(schema, lookup ++ [status: :removed])
      else
        # A required field (e.g. order_id) is missing from attrs. Skip the
        # lookup — Ecto doesn't allow nil in a query like this — and let the
        # insert below fail normally with an ordinary changeset error instead.
        nil
      end

    if removed_review do
      revive_review(removed_review, schema, attrs)
    else
      # struct(schema) builds an empty struct for whichever module was
      # passed in — the same as writing %VendorReview{} directly, just
      # using a variable since this function doesn't know which schema it
      # is until it runs.
      new_review = struct(schema)
      changeset = schema.changeset(new_review, attrs)
      Repo.insert(changeset)
    end
  end

  # Applies the normal content changeset (new stars/body/submitted_at) plus
  # bringing status back to :active, in one update. Bypasses status_changeset/2
  # (which only ever touches :status) since this needs both content and status
  # in a single write.
  defp revive_review(review, schema, attrs) do
    review
    |> schema.changeset(attrs)
    |> Ecto.Changeset.put_change(:status, :active)
    |> Ecto.Changeset.put_change(
      :status_changed_at,
      DateTime.utc_now() |> DateTime.truncate(:second)
    )
    |> Repo.update()
  end

  @doc """
  True if a vendor (`artist_id`) may report this buyer: the buyer has
  an order with the artist, or has ever sent the artist a message (a
  buyer can harass without ordering). Both without a time limit. The
  check exists so the report page can't be used to walk through user
  ids; a report is only read by an admin, never acted on by itself.
  """
  def may_report_buyer?(artist_id, buyer_id) do
    ArtsyNeighbor.Orders.artist_has_order_from_buyer?(artist_id, buyer_id) or
      ArtsyNeighbor.Conversations.buyer_has_messaged_artist?(buyer_id, artist_id)
  end

  @doc """
  True if the person in `scope` may report this subject (what
  `resolve_subject/2` returned). The report page shows the subject's
  name, so it must open only for something the person can already
  see; otherwise anyone could walk through the ids and collect names
  of hidden artists, draft works, or reviewed buyers. The page treats
  `false` exactly like an id that doesn't exist.

    * an artist — public (`:active`), or the person has an order or a
      conversation with them
    * a buyer — the person is a vendor the buyer has dealt with
      (`may_report_buyer?/2`), and their profile hasn't been removed
      from the site (read from the database, not the scope)
    * a work — public, or the person has bought it
    * a review of an artist or of a work — shown publicly, or the
      person is the artist it's about
    * a review of a buyer (never shown publicly) — the person is the
      buyer it's about

  Reporting oneself is refused separately, by the page.
  """
  def may_report?(%{user: user}, %{type: "vendor", record: artist}) do
    artist.status == :active or dealt_with_artist?(user.id, artist.id)
  end

  def may_report?(%{artist: nil}, %{type: "buyer"}), do: false

  def may_report?(%{artist: artist}, %{type: "buyer", record: buyer}) do
    artist_removed? =
      Repo.exists?(
        from(a in ArtsyNeighbor.Artists.Artist,
          where: a.id == ^artist.id and a.status == :removed
        )
      )

    not artist_removed? and may_report_buyer?(artist.id, buyer.id)
  end

  def may_report?(%{user: user}, %{type: "product", record: product}) do
    product_public?(product.id) or bought_product?(user.id, product.id)
  end

  def may_report?(%{user: user}, %{type: "vendor_review_of", record: review}) do
    cond do
      review.status != :active -> false
      review.artist.user_id == user.id -> true
      true -> review.artist.status == :active and vendor_review_public?(review.id)
    end
  end

  def may_report?(%{user: user}, %{type: "product_review_of", record: review}) do
    cond do
      review.status != :active ->
        false

      artist_user_id_of_product(review.product_id) == user.id ->
        true

      true ->
        product_public?(review.product_id) and
          product_review_public?(review.product_id, review.id)
    end
  end

  def may_report?(%{user: user}, %{type: "buyer_review_of", record: review}) do
    review.status == :active and review.buyer_id == user.id
  end

  def may_report?(_scope, _resolved), do: false

  # The person has an order with the artist, or a conversation with
  # them as the buyer.
  defp dealt_with_artist?(user_id, artist_id) do
    ArtsyNeighbor.Orders.artist_has_order_from_buyer?(artist_id, user_id) or
      Repo.exists?(
        from(c in ArtsyNeighbor.Conversations.Conversation,
          where: c.buyer_id == ^user_id and c.artist_id == ^artist_id
        )
      )
  end

  # Shown to the public: see Products.only_available/1.
  defp product_public?(product_id) do
    from(p in ArtsyNeighbor.Products.Product, where: p.id == ^product_id)
    |> ArtsyNeighbor.Products.only_available()
    |> Repo.exists?()
  end

  # The person has the work in one of their orders (in any status).
  defp bought_product?(user_id, product_id) do
    from(item in ArtsyNeighbor.Orders.OrderItem,
      join: o in ArtsyNeighbor.Orders.Order,
      on: o.id == item.order_id,
      where: item.product_id == ^product_id and o.buyer_id == ^user_id
    )
    |> Repo.exists?()
  end

  defp artist_user_id_of_product(product_id) do
    from(p in ArtsyNeighbor.Products.Product,
      join: a in ArtsyNeighbor.Artists.Artist,
      on: a.id == p.artist_id,
      where: p.id == ^product_id,
      select: a.user_id
    )
    |> Repo.one()
  end

  defp vendor_review_public?(review_id) do
    from(vr in all_visible_vendor_reviews(), where: vr.id == ^review_id)
    |> Repo.exists?()
  end

  defp product_review_public?(product_id, review_id) do
    from(pr in visible_product_reviews(product_id), where: pr.id == ^review_id)
    |> Repo.exists?()
  end

  #
  # A report of a buyer comes from a vendor. If the reporter's artist
  # profile has been removed (also after the report page opened, which
  # checked may_report?/2), it is refused with {:error, :artist_removed},
  # checked under a shared lock as in create_buyer_review/1.
  def create_flag(attrs) do
    insert = fn ->
      %Flag{}
      |> Flag.changeset(attrs)
      |> Repo.insert()
    end

    if Map.get(attrs, :subject_type) == "buyer" do
      Repo.transact(fn ->
        if Artists.removed_with_share_lock?(reporter_artist_id(Map.get(attrs, :reporter_id))) do
          {:error, :artist_removed}
        else
          insert.()
        end
      end)
    else
      insert.()
    end
  end

  # The id of the reporter's artist profile, or nil (no profile, or no
  # reporter given: the insert then fails on its own).
  defp reporter_artist_id(nil), do: nil

  defp reporter_artist_id(user_id) do
    ArtsyNeighbor.Artists.Artist
    |> where([a], a.user_id == ^user_id)
    |> select([a], a.id)
    |> Repo.one()
  end

  # ---------------------------------------------------------------------------
  # Read — reviews per order
  # ---------------------------------------------------------------------------

  # Scoped to status: :active — a soft-deleted review reads as "no review
  # yet" (so the review form's create-vs-edit check offers a fresh form,
  # which create_vendor_review/1 then revives in place) rather than
  # resurfacing removed content. Whether one was ever written is
  # vendor_review_written?/1 and buyer_review_written?/1 below.
  def get_vendor_review_for_order(order_id) do
    Repo.get_by(VendorReview, order_id: order_id, status: :active)
  end

  def get_buyer_review_for_order(order_id) do
    Repo.get_by(BuyerReview, order_id: order_id, status: :active)
  end

  def get_product_reviews_for_order(order_id) do
    ProductReview
    |> where(order_id: ^order_id, status: :active)
    |> Repo.all()
  end

  @doc """
  True if the buyer of this order has written a review of the vendor,
  also if they have deleted it since. Having written one is what lets
  them see the vendor's review of them (and makes the vendor's review
  of the order count as answered, see below), and deleting their own
  review must not hide the other side's again.
  """
  def vendor_review_written?(order_id) do
    Repo.exists?(from(vr in VendorReview, where: vr.order_id == ^order_id))
  end

  @doc """
  True if the vendor of this order has written a review of the buyer,
  also if they have deleted it since. See vendor_review_written?/1.
  """
  def buyer_review_written?(order_id) do
    Repo.exists?(from(br in BuyerReview, where: br.order_id == ^order_id))
  end

  # ---------------------------------------------------------------------------
  # Read — visible reviews for public display
  #
  # A review is visible if both parties have written one, OR the review
  # window of the order is over (see "Windows" below). Visibility is
  # computed on read so no background job is needed.
  #
  # "Written" counts a review its writer has deleted since (status
  # :removed; the row stays): otherwise someone could hide the other
  # side's review of them again by deleting their own. So the joins to
  # the other side's review below don't look at its status.
  # ---------------------------------------------------------------------------

  @doc """
  The artist's visible reviews (see above), newest first, each with its
  reviewer and the order's items (with their products, first added
  first) preloaded, for the artist page.

  Options, for showing them a page at a time:

    * `:limit` — at most this many (default: all)
    * `:offset` — skip this many first (default: 0)
  """
  def list_vendor_reviews_for_artist(artist_id, opts \\ []) do
    limit = Keyword.get(opts, :limit)
    offset = Keyword.get(opts, :offset, 0)

    query =
      from(vr in visible_vendor_reviews(artist_id),
        # id as a tie-breaker, so pages don't overlap when two reviews
        # have the same submitted_at
        order_by: [desc: vr.submitted_at, desc: vr.id],
        offset: ^offset
      )

    query = if limit, do: limit(query, ^limit), else: query

    # The order's works in the order they were added, so a page that
    # names only the first one always names the same one.
    items_query = from(item in ArtsyNeighbor.Orders.OrderItem, order_by: item.id)

    query
    |> Repo.all()
    |> Repo.preload([:reviewer, order: [items: {items_query, :product}]])
  end

  @doc """
  How many visible reviews the artist has and their average, rounded to
  one decimal: `%{count: 6, average: 4.2}`. The average is nil when there
  are none.
  """
  def vendor_review_summary(artist_id) do
    {count, average} =
      from(vr in visible_vendor_reviews(artist_id), select: {count(vr.id), avg(vr.stars)})
      |> Repo.one()

    %{count: count, average: round_average(average)}
  end

  @doc """
  A query for every artist's review count and average, one row per
  artist with at least one visible review:
  `%{artist_id: 50, count: 6, average: #Decimal<4.1666>}` (the average
  not rounded). For other queries to join to, e.g.
  `Artists.list_popular_artists/1`.
  """
  def vendor_review_summaries_query do
    from(vr in all_visible_vendor_reviews(),
      group_by: vr.artist_id,
      select: %{artist_id: vr.artist_id, count: count(vr.id), average: avg(vr.stars)}
    )
  end

  # The artist's reviews that the public may see.
  defp visible_vendor_reviews(artist_id) do
    from(vr in all_visible_vendor_reviews(), where: vr.artist_id == ^artist_id)
  end

  # Every artist's reviews that the public may see: not removed, and
  # either the artist has written a review of the buyer too (also if
  # deleted since), or the review window is over.
  defp all_visible_vendor_reviews do
    window_cutoff = review_window_cutoff()

    from(vr in VendorReview,
      left_join: br in BuyerReview,
      on: br.order_id == vr.order_id,
      join: o in ArtsyNeighbor.Orders.Order,
      on: o.id == vr.order_id,
      where: vr.status == :active,
      where: not is_nil(br.id) or o.completed_at <= ^window_cutoff
    )
  end

  defp round_average(nil), do: nil
  defp round_average(average), do: average |> Decimal.to_float() |> Float.round(1)

  def list_buyer_reviews_for_user(buyer_id) do
    window_cutoff = review_window_cutoff()

    from(br in BuyerReview,
      left_join: vr in VendorReview,
      on: vr.order_id == br.order_id,
      join: o in ArtsyNeighbor.Orders.Order,
      on: o.id == br.order_id,
      where: br.buyer_id == ^buyer_id,
      where: br.status == :active,
      where: not is_nil(vr.id) or o.completed_at <= ^window_cutoff,
      order_by: [desc: br.submitted_at]
    )
    |> Repo.all()
  end

  @doc """
  The reviews of one work that the public may see, newest first, with
  each reviewer loaded (for their name).
  """
  def list_product_reviews_for_product(product_id) do
    from(pr in visible_product_reviews(product_id),
      # id as a tie-breaker, for a steady order when two reviews have the
      # same submitted_at
      order_by: [desc: pr.submitted_at, desc: pr.id]
    )
    |> Repo.all()
    |> Repo.preload(:reviewer)
  end

  @doc """
  How many visible reviews the work has and their average, rounded to
  one decimal: `%{count: 2, average: 4.5}`. The average is nil when there
  are none.
  """
  def product_review_summary(product_id) do
    {count, average} =
      from(pr in visible_product_reviews(product_id),
        select: {count(pr.id), avg(pr.stars)}
      )
      |> Repo.one()

    %{count: count, average: round_average(average)}
  end

  # The work's reviews that the public may see: not removed, and either
  # the artist and the buyer have both reviewed each other (also if
  # deleted since), or the review window is over.
  defp visible_product_reviews(product_id) do
    window_cutoff = review_window_cutoff()

    from(pr in ProductReview,
      join: o in ArtsyNeighbor.Orders.Order,
      on: o.id == pr.order_id,
      left_join: vr in VendorReview,
      on: vr.order_id == pr.order_id,
      left_join: br in BuyerReview,
      on: br.order_id == pr.order_id,
      where: pr.product_id == ^product_id,
      where: pr.status == :active,
      where: (not is_nil(vr.id) and not is_nil(br.id)) or o.completed_at <= ^window_cutoff
    )
  end

  # ---------------------------------------------------------------------------
  # Aggregation — average star ratings
  # ---------------------------------------------------------------------------

  def avg_rating_for_artist(artist_id) do
    vendor_review_summary(artist_id).average
  end

  def avg_rating_for_buyer(buyer_id) do
    window_cutoff = review_window_cutoff()

    from(br in BuyerReview,
      left_join: vr in VendorReview,
      on: vr.order_id == br.order_id,
      join: o in ArtsyNeighbor.Orders.Order,
      on: o.id == br.order_id,
      where: br.buyer_id == ^buyer_id,
      where: br.status == :active,
      where: not is_nil(vr.id) or o.completed_at <= ^window_cutoff,
      select: avg(br.stars)
    )
    |> Repo.one()
    |> then(fn avg -> if avg, do: avg |> Decimal.to_float() |> Float.round(1), else: nil end)
  end

  def avg_rating_for_product(product_id) do
    product_review_summary(product_id).average
  end

  # ---------------------------------------------------------------------------
  # Read — flags (admin)
  # ---------------------------------------------------------------------------

  def list_flags(filters \\ %{}) do
    Flag
    |> filter_flags_by_status(filters["status"])
    |> filter_flags_by_subject_type(filters["subject_type"])
    |> filter_flags_by_reporter(filters["reporter_id"])
    |> order_by([f], asc: f.inserted_at)
    |> Repo.all()
  end

  def get_flags_for(subject_type, subject_id) do
    Flag
    |> where(subject_type: ^subject_type, subject_id: ^subject_id)
    |> order_by([f], asc: f.inserted_at)
    |> Repo.all()
  end

  def pending_flag_count do
    Flag
    |> where(status: :pending)
    |> Repo.aggregate(:count, :id)
  end

  defp filter_flags_by_status(query, nil), do: query
  defp filter_flags_by_status(query, status), do: where(query, [f], f.status == ^status)

  defp filter_flags_by_subject_type(query, nil), do: query
  defp filter_flags_by_subject_type(query, type), do: where(query, [f], f.subject_type == ^type)

  defp filter_flags_by_reporter(query, nil), do: query
  defp filter_flags_by_reporter(query, id), do: where(query, [f], f.reporter_id == ^id)

  # ---------------------------------------------------------------------------
  # Read — flags (reporting)
  # ---------------------------------------------------------------------------

  @doc """
  Resolves a subject_type + subject_id pair (as passed on the URL to
  FlagLive.New) into the real record being reported, so the reporting flow
  can confirm it exists and show what/who it is before the reporter
  submits.

  Handles all six subject types Flag itself allows, for consistency, even
  though — as of this writing — nothing in the UI actually links to
  flagging a review yet (reviews aren't shown publicly anywhere; only the
  two parties on an order ever see one, on their own private order pages).
  Wiring up entry-point links for "vendor_review_of"/"buyer_review_of"/
  "product_review_of" is deferred to a future UI pass, alongside a public
  reviews display and admin flag moderation — see CLAUDE.md.

  Does not filter by status/availability: a report is often about
  something that's already gone inactive/archived, and existence is the
  only requirement.
  """
  def resolve_subject("vendor", id) do
    with {:ok, id} <- parse_id(id),
         %ArtsyNeighbor.Artists.Artist{} = artist <- Repo.get(ArtsyNeighbor.Artists.Artist, id) do
      {:ok,
       %{
         type: "vendor",
         record: artist,
         display_name: artist.nickname,
         owner_user_id: artist.user_id
       }}
    else
      nil -> {:error, :not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def resolve_subject("buyer", id) do
    with {:ok, id} <- parse_id(id),
         %ArtsyNeighbor.Accounts.User{} = user <- Repo.get(ArtsyNeighbor.Accounts.User, id) do
      {:ok, %{type: "buyer", record: user, display_name: user.username, owner_user_id: user.id}}
    else
      nil -> {:error, :not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def resolve_subject("product", id) do
    with {:ok, id} <- parse_id(id),
         %ArtsyNeighbor.Products.Product{} = product <-
           Repo.get(ArtsyNeighbor.Products.Product, id) |> Repo.preload(:artist) do
      owner_user_id = product.artist && product.artist.user_id

      {:ok,
       %{
         type: "product",
         record: product,
         display_name: product.title,
         owner_user_id: owner_user_id
       }}
    else
      nil -> {:error, :not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def resolve_subject("vendor_review_of", id) do
    with {:ok, id} <- parse_id(id),
         %VendorReview{} = review <- Repo.get(VendorReview, id) |> Repo.preload(:artist) do
      {:ok,
       %{
         type: "vendor_review_of",
         record: review,
         display_name: "Review of #{review.artist.nickname}",
         owner_user_id: review.reviewer_id
       }}
    else
      nil -> {:error, :not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def resolve_subject("buyer_review_of", id) do
    with {:ok, id} <- parse_id(id),
         %BuyerReview{} = review <- Repo.get(BuyerReview, id) |> Repo.preload(:buyer) do
      {:ok,
       %{
         type: "buyer_review_of",
         record: review,
         display_name: "Review of #{review.buyer.username}",
         owner_user_id: review.reviewer_id
       }}
    else
      nil -> {:error, :not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def resolve_subject("product_review_of", id) do
    with {:ok, id} <- parse_id(id),
         %ProductReview{} = review <- Repo.get(ProductReview, id) |> Repo.preload(:product) do
      {:ok,
       %{
         type: "product_review_of",
         record: review,
         display_name: "Review of #{review.product.title}",
         owner_user_id: review.reviewer_id
       }}
    else
      nil -> {:error, :not_found}
      :error -> {:error, :invalid_id}
    end
  end

  def resolve_subject(_unsupported_type, _id), do: {:error, :unsupported_subject_type}

  defp parse_id(id) when is_integer(id), do: {:ok, id}

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {int, ""} -> {:ok, int}
      _ -> :error
    end
  end

  defp parse_id(_), do: :error

  @doc """
  Returns the reporter's existing :pending flag on this exact subject, or
  nil. Used by FlagLive.New at mount time to short-circuit the form with a
  "you already reported this" message rather than letting the reporter
  fill it out and hit the partial-unique-index violation on submit.
  """
  def pending_flag_from(reporter_id, subject_type, subject_id) do
    Flag
    |> where(
      reporter_id: ^reporter_id,
      subject_type: ^subject_type,
      subject_id: ^subject_id,
      status: :pending
    )
    |> Repo.one()
  end

  # ---------------------------------------------------------------------------
  # Nav badge — pending review counts
  # ---------------------------------------------------------------------------

  def pending_reviews_of_vendor_count(user_id) do
    cutoff = review_window_cutoff()

    from(o in ArtsyNeighbor.Orders.Order,
      left_join: vr in VendorReview,
      on: vr.order_id == o.id and vr.status == :active,
      where: o.buyer_id == ^user_id,
      where: o.status == :completed,
      where: not is_nil(o.completed_at),
      # still in the review window (see review_window_cutoff/0)
      where: o.completed_at > ^cutoff,
      where: is_nil(vr.id),
      select: count(o.id)
    )
    |> Repo.one()
  end

  def pending_reviews_of_buyer_count(user_id) do
    cutoff = review_window_cutoff()

    from(o in ArtsyNeighbor.Orders.Order,
      join: a in ArtsyNeighbor.Artists.Artist,
      on: a.id == o.artist_id,
      left_join: br in BuyerReview,
      on: br.order_id == o.id and br.status == :active,
      where: a.user_id == ^user_id,
      where: o.status == :completed,
      where: not is_nil(o.completed_at),
      # still in the review window (see review_window_cutoff/0)
      where: o.completed_at > ^cutoff,
      where: is_nil(br.id),
      select: count(o.id)
    )
    |> Repo.one()
  end

  # Returns a MapSet of order IDs where the buyer has already submitted a
  # vendor review — used to drive the "Reviewed / Pending" pill on order rows.
  def reviewed_order_ids_as_buyer(user_id) do
    from(r in VendorReview,
      where: r.reviewer_id == ^user_id and r.status == :active,
      select: r.order_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # Returns a MapSet of order IDs where the vendor has already submitted a
  # buyer review — used to drive the "Reviewed / Pending" pill on sales rows.
  def reviewed_order_ids_as_vendor(user_id) do
    from(r in BuyerReview,
      where: r.reviewer_id == ^user_id and r.status == :active,
      select: r.order_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # ---------------------------------------------------------------------------
  # Update — within the edit window
  # ---------------------------------------------------------------------------

  def update_vendor_review(%VendorReview{} = review, attrs) do
    if within_edit_window?(review) do
      review |> VendorReview.changeset(attrs) |> Repo.update()
    else
      {:error, :edit_window_expired}
    end
  end

  # Refused for a removed artist, like create_buyer_review/1.
  def update_buyer_review(%BuyerReview{} = review, attrs) do
    unless_order_artist_removed(review.order_id, fn ->
      if within_edit_window?(review) do
        review |> BuyerReview.changeset(attrs) |> Repo.update()
      else
        {:error, :edit_window_expired}
      end
    end)
  end

  def update_product_review(%ProductReview{} = review, attrs) do
    if within_edit_window?(review) do
      review |> ProductReview.changeset(attrs) |> Repo.update()
    else
      {:error, :edit_window_expired}
    end
  end

  # ---------------------------------------------------------------------------
  # Soft delete — the day-to-day path. A status flip, not a real Repo.delete,
  # so an admin can still see removed reviews and create_*_review/1 can
  # revive one if the same reviewer resubmits for the same order.
  # ---------------------------------------------------------------------------

  def soft_delete_vendor_review(%VendorReview{} = review, opts \\ []) do
    if opts[:admin] || within_edit_window?(review) do
      review |> VendorReview.status_changeset(%{status: :removed}) |> Repo.update()
    else
      {:error, :edit_window_expired}
    end
  end

  # A removed artist can't delete their review of a buyer (as for
  # create_buyer_review/1); an admin (opts[:admin]) still can.
  def soft_delete_buyer_review(%BuyerReview{} = review, opts \\ []) do
    if opts[:admin] do
      review |> BuyerReview.status_changeset(%{status: :removed}) |> Repo.update()
    else
      unless_order_artist_removed(review.order_id, fn ->
        if within_edit_window?(review) do
          review |> BuyerReview.status_changeset(%{status: :removed}) |> Repo.update()
        else
          {:error, :edit_window_expired}
        end
      end)
    end
  end

  def soft_delete_product_review(%ProductReview{} = review, opts \\ []) do
    if opts[:admin] || within_edit_window?(review) do
      review |> ProductReview.status_changeset(%{status: :removed}) |> Repo.update()
    else
      {:error, :edit_window_expired}
    end
  end

  # ---------------------------------------------------------------------------
  # Hard delete — the narrow, exceptional path (dev/testing, or content an
  # admin wants truly gone rather than just hidden). No edit-window gate:
  # unlike soft delete, this isn't a day-to-day action a reviewer reaches for
  # themselves, so there's nothing to bypass. Matches every other entity's
  # hard_delete_<entity>/1 shape (CLAUDE.md) — arity 1, since the opts-based
  # admin bypass that soft_delete_*_review/2 needs doesn't apply here.
  #
  # Each of these also cleans up any Flag rows reporting the review directly
  # ("vendor_review_of"/"buyer_review_of"/"product_review_of") — same class
  # of cleanup as Products.hard_delete_product/2 and Artists.hard_delete_artist/1,
  # and done by the same shared helper, ArtsyNeighbor.HardDelete:
  # Flag.subject_id is a polymorphic reference with no real DB-level FK, so
  # it can't cascade and has to be done by hand.
  # ---------------------------------------------------------------------------

  def hard_delete_vendor_review(%VendorReview{} = review) do
    delete_review_with_flags(review, "vendor_review_of")
  end

  def hard_delete_buyer_review(%BuyerReview{} = review) do
    delete_review_with_flags(review, "buyer_review_of")
  end

  def hard_delete_product_review(%ProductReview{} = review) do
    delete_review_with_flags(review, "product_review_of")
  end

  defp delete_review_with_flags(review, subject_type) do
    HardDelete.delete_with_flags(review, fn _repo, locked_review ->
      %{flag_subjects: %{subject_type => [locked_review.id]}}
    end)
  end

  # ---------------------------------------------------------------------------
  # Flag resolution (admin)
  # ---------------------------------------------------------------------------

  def resolve_flag(%Flag{} = flag, admin_user_id) do
    flag
    |> Flag.resolution_changeset(%{
      status: :reviewed,
      reviewed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      reviewed_by: admin_user_id
    })
    |> Repo.update()
  end

  def dismiss_flag(%Flag{} = flag, admin_user_id) do
    flag
    |> Flag.resolution_changeset(%{
      status: :dismissed,
      reviewed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      reviewed_by: admin_user_id
    })
    |> Repo.update()
  end

  # ---------------------------------------------------------------------------
  # Windows (see the two limits at the top of this file)
  #
  # Every check of a window goes through the functions below, so they all
  # agree on the same instant: the review window is open while "now" is
  # before review_window_closes_at/1, and closed from that instant on; the
  # queries use review_window_cutoff/0, which says the same thing.
  # ---------------------------------------------------------------------------

  def review_window_days, do: @review_window_days

  def edit_window_days, do: @edit_window_days

  @doc """
  The moment the review window of a completed order closes:
  `review_window_days/0` after it was completed. nil for an order that
  isn't completed (no `completed_at`).
  """
  def review_window_closes_at(%{completed_at: nil}), do: nil

  def review_window_closes_at(%{completed_at: completed_at}) do
    DateTime.add(completed_at, @review_window_days, :day)
  end

  @doc """
  True while new reviews of this order can be written: it is completed,
  and its review window hasn't closed yet.
  """
  def review_window_open?(order) do
    case review_window_closes_at(order) do
      nil -> false
      closes_at -> DateTime.before?(DateTime.utc_now(), closes_at)
    end
  end

  # For queries: the review window of an order completed after this
  # moment is still open (completed_at > cutoff), and that of one
  # completed at it or before is closed (completed_at <= cutoff). The
  # same as review_window_open?/1, turned around:
  # now < completed_at + window  <=>  completed_at > now - window.
  defp review_window_cutoff do
    DateTime.add(DateTime.utc_now(), -@review_window_days, :day)
  end

  @doc """
  How many days are left to write a review of this order, for the pages:
  rounded up, so on the last day it is 1, never 0 while the window is
  still open. 0 once it has closed (or the order isn't completed).
  """
  def days_remaining_in_window(order) do
    now = DateTime.utc_now()
    closes_at = review_window_closes_at(order)

    if closes_at && DateTime.before?(now, closes_at) do
      seconds_left = DateTime.diff(closes_at, now, :second)
      max(ceil(seconds_left / @seconds_in_a_day), 1)
    else
      0
    end
  end

  @doc """
  The moment a review can no longer be changed or deleted by its writer:
  `edit_window_days/0` after it was submitted (written, or written again
  after being deleted).
  """
  def edit_window_closes_at(review) do
    DateTime.add(review.submitted_at, @edit_window_days, :day)
  end

  def within_edit_window?(review) do
    DateTime.before?(DateTime.utc_now(), edit_window_closes_at(review))
  end

  @doc """
  What the pages say when a review can no longer be changed or deleted
  (`{:error, :edit_window_expired}`).
  """
  def edit_window_closed_message do
    "Reviews can only be changed for #{@edit_window_days} days after they are written."
  end

  @doc """
  True if the order has a review of one of its works that the buyer can
  still change. With that, the page for reviewing the works opens even
  after the review window has closed.
  """
  def any_product_review_editable?(order_id) do
    order_id
    |> get_product_reviews_for_order()
    |> Enum.any?(fn review -> within_edit_window?(review) end)
  end
end
