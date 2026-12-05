defmodule ArtsyNeighbor.Reviews do
  import Ecto.Query, warn: false
  alias ArtsyNeighbor.Repo

  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.HardDelete
  alias ArtsyNeighbor.Orders.Order
  alias ArtsyNeighbor.Orders.OrderItem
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
  # Who is acting
  #
  # Every function that writes, changes or deletes a review takes the
  # caller's scope first (as in Orders and Products) and decides from the
  # database, never from the order or review the page passed in (it may
  # be out of date, and the page may have been tampered with):
  #
  #   * The order is read again, and the caller's part in it worked out
  #     from the scope: the order's buyer writes the review of the vendor
  #     and the reviews of the works; the order's artist writes the review
  #     of the buyer. Anyone else gets {:error, :unauthorized}.
  #   * Who a review is by and about (reviewer_id, artist_id, buyer_id,
  #     product_id, order_id) is set here, from the scope and the order.
  #     The changesets cast only what the writer types, stars and body.
  #   * A new review: the order must be completed
  #     ({:error, :not_completed}) and its review window open
  #     ({:error, :review_window_closed}); a work must be in the order
  #     ({:error, :not_in_order}); one already written and not deleted:
  #     {:error, :already_reviewed}.
  #   * Changing or deleting a review: it is read again with its row
  #     locked. Gone or deleted meanwhile: {:error, :not_found}. Its
  #     edit window must be open ({:error, :edit_window_expired}).
  #   * The vendor's side (the review of a buyer) is refused when the
  #     artist profile has been removed ({:error, :artist_removed}),
  #     read with a share lock on the artist's row, taken first (see
  #     "Lock order" in Artists).
  #   * An admin can delete any review, at any time (soft_delete_*_review/2
  #     with an admin's scope), but can't write or change one. A review
  #     an admin deleted is marked (removed_by_admin), and its writer
  #     can't write it again: {:error, :removed_by_admin}. One its writer
  #     deleted can be written again (see "Create").
  #
  # The hard deletes (hard_delete_*_review/1, near the end) take no
  # scope: they are for admins and tests only, never called by a page.
  # ---------------------------------------------------------------------------

  # ---------------------------------------------------------------------------
  # Create
  #
  # Writing a review again after deleting it counts as writing a new one:
  # it needs the review window open, like the first time, and its edit
  # window starts again. Not after an admin deleted it, though
  # ({:error, :removed_by_admin}).
  # ---------------------------------------------------------------------------

  @doc """
  The buyer of `order` writes their review of its vendor. `attrs` holds
  `stars` and `body`; everything else is taken from the scope and the
  order (see "Who is acting" above).

  If the buyer wrote one before and deleted it (status :removed), that
  row is revived instead of a new one inserted: the old row still holds
  the order's place in the unique index on order_id, and keeping it also
  keeps any reports of it tied to it.
  """
  def create_vendor_review(scope, %Order{} = order, attrs) do
    Repo.transact(fn ->
      with {:ok, order} <- order_for_new_review(scope, order.id, VendorReview) do
        new_review = %VendorReview{
          order_id: order.id,
          reviewer_id: scope.user.id,
          artist_id: order.artist_id
        }

        save_new_review(new_review, [order_id: order.id], attrs)
      end
    end)
  end

  @doc """
  The artist of `order` writes their review of its buyer. As
  `create_vendor_review/3`, and also refused with
  `{:error, :artist_removed}` when the artist's profile has been removed
  from the site (audit S-8).
  """
  def create_buyer_review(scope, %Order{} = order, attrs) do
    Repo.transact(fn ->
      with {:ok, order} <- order_for_new_review(scope, order.id, BuyerReview),
           :ok <- refuse_removed_artist(order.artist_id) do
        new_review = %BuyerReview{
          order_id: order.id,
          reviewer_id: scope.user.id,
          buyer_id: order.buyer_id
        }

        save_new_review(new_review, [order_id: order.id], attrs)
      end
    end)
  end

  @doc """
  The buyer of `order` writes their review of one of its works. As
  `create_vendor_review/3`; refused with `{:error, :not_in_order}` when
  the work isn't in the order. One review per work per order.
  """
  def create_product_review(scope, %Order{} = order, product_id, attrs) do
    Repo.transact(fn ->
      with {:ok, order} <- order_for_new_review(scope, order.id, ProductReview),
           :ok <- check_product_in_order(order.id, product_id) do
        new_review = %ProductReview{
          order_id: order.id,
          reviewer_id: scope.user.id,
          product_id: product_id
        }

        save_new_review(new_review, [order_id: order.id, product_id: product_id], attrs)
      end
    end)
  end

  # The order with this id, as it is now, if the person in `scope` may
  # write a new review of the kind `schema` of it (see "Who is acting").
  # The order isn't locked: a completed order doesn't change any more.
  defp order_for_new_review(scope, order_id, schema) do
    order = Repo.get(Order, order_id)

    cond do
      is_nil(order) -> {:error, :not_found}
      not writer?(scope, order, schema) -> {:error, :unauthorized}
      order.status != :completed -> {:error, :not_completed}
      not review_window_open?(order) -> {:error, :review_window_closed}
      true -> {:ok, order}
    end
  end

  # True if the person in `scope` is the one who writes reviews of the
  # kind `schema` for this order: its buyer for reviews of the vendor and
  # of the works, its artist for the review of the buyer.
  defp writer?(%Scope{user: %User{id: user_id}}, order, VendorReview),
    do: user_id == order.buyer_id

  defp writer?(%Scope{user: %User{id: user_id}}, order, ProductReview),
    do: user_id == order.buyer_id

  defp writer?(%Scope{artist: %Artist{id: artist_id}}, order, BuyerReview),
    do: artist_id == order.artist_id

  # No scope (a logged-out visitor), no user, or no artist profile.
  defp writer?(_scope, _order, _schema), do: false

  # :ok, or {:error, :artist_removed} if the artist's profile has been
  # removed. Reads the status with a share lock held until the
  # transaction ends (Artists.removed_with_share_lock?/1), so a removal
  # can't slip in before the change is saved.
  defp refuse_removed_artist(artist_id) do
    if Artists.removed_with_share_lock?(artist_id) do
      {:error, :artist_removed}
    else
      :ok
    end
  end

  # :ok if the work with this id is in the order, {:error, :not_in_order}
  # otherwise (also for an id that isn't a number: it comes from a page).
  defp check_product_in_order(order_id, product_id) when is_integer(product_id) do
    in_order? =
      Repo.exists?(
        from(item in OrderItem,
          where: item.order_id == ^order_id and item.product_id == ^product_id
        )
      )

    if in_order?, do: :ok, else: {:error, :not_in_order}
  end

  defp check_product_in_order(_order_id, _product_id), do: {:error, :not_in_order}

  # Saves `new_review` (a struct with who it is by and about already
  # filled in) with the stars and body from `attrs`.
  #
  # `lookup` holds the fields that make "the same review" for this kind:
  # order_id for a review of the vendor or of the buyer, order_id and
  # product_id for a review of a work (an order can have several). If a
  # deleted review (status :removed) with those values exists, it is
  # revived with the new stars and body instead of a new row inserted
  # (see create_vendor_review/3), unless an admin deleted it
  # ({:error, :removed_by_admin}). It is locked first, so two saves at the
  # same moment take turns. If there is already an active review (written
  # in another tab, or at the same moment), the insert fails on the
  # unique index: {:error, :already_reviewed}.
  defp save_new_review(%schema{} = new_review, lookup, attrs) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    removed_review =
      from(r in schema, where: ^lookup, where: r.status == :removed, lock: "FOR UPDATE")
      |> Repo.one()

    cond do
      is_nil(removed_review) ->
        insert_new_review(new_review, attrs, now)

      removed_review.removed_by_admin ->
        {:error, :removed_by_admin}

      true ->
        removed_review
        |> schema.changeset(attrs)
        |> Ecto.Changeset.put_change(:reviewer_id, new_review.reviewer_id)
        |> Ecto.Changeset.put_change(:submitted_at, now)
        |> Ecto.Changeset.put_change(:status, :active)
        |> Ecto.Changeset.put_change(:status_changed_at, now)
        |> Repo.update()
    end
  end

  defp insert_new_review(%schema{} = new_review, attrs, now) do
    insert_result =
      new_review
      |> schema.changeset(attrs)
      |> Ecto.Changeset.put_change(:submitted_at, now)
      |> Repo.insert()

    case insert_result do
      {:error, changeset} ->
        if unique_index_error?(changeset) do
          {:error, :already_reviewed}
        else
          {:error, changeset}
        end

      {:ok, review} ->
        {:ok, review}
    end
  end

  # True if the changeset was refused by the database's unique index
  # (unique_constraint in the schema's changeset): the review exists.
  defp unique_index_error?(changeset) do
    Enum.any?(changeset.errors, fn {_field, {_message, opts}} ->
      opts[:constraint] == :unique
    end)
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
  # checked under a shared lock as in create_buyer_review/3.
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
  # which create_vendor_review/3 then revives in place) rather than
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

  @doc """
  True if an admin has deleted the buyer's review of the vendor for this
  order: the pages then say so instead of offering to write one (it
  can't be written again, see "Who is acting").
  """
  def vendor_review_removed_by_admin?(order_id) do
    Repo.exists?(
      from(vr in VendorReview, where: vr.order_id == ^order_id and vr.removed_by_admin)
    )
  end

  @doc "As `vendor_review_removed_by_admin?/1`, for the review of the buyer."
  def buyer_review_removed_by_admin?(order_id) do
    Repo.exists?(from(br in BuyerReview, where: br.order_id == ^order_id and br.removed_by_admin))
  end

  @doc """
  The ids of the works of this order whose review an admin has deleted,
  as a MapSet (see `vendor_review_removed_by_admin?/1`).
  """
  def product_ids_removed_by_admin(order_id) do
    from(pr in ProductReview,
      where: pr.order_id == ^order_id and pr.removed_by_admin,
      select: pr.product_id
    )
    |> Repo.all()
    |> MapSet.new()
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
      # A review an admin deleted counts as done: it can't be written
      # again (see "Who is acting").
      left_join: vr in VendorReview,
      on: vr.order_id == o.id and (vr.status == :active or vr.removed_by_admin),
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
      # A review an admin deleted counts as done (as above).
      left_join: br in BuyerReview,
      on: br.order_id == o.id and (br.status == :active or br.removed_by_admin),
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
  # A review an admin deleted counts too: it can't be written again.
  def reviewed_order_ids_as_buyer(user_id) do
    from(r in VendorReview,
      where: r.reviewer_id == ^user_id and (r.status == :active or r.removed_by_admin),
      select: r.order_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # Returns a MapSet of order IDs where the vendor has already submitted a
  # buyer review — used to drive the "Reviewed / Pending" pill on sales rows.
  # A review an admin deleted counts too (as above).
  def reviewed_order_ids_as_vendor(user_id) do
    from(r in BuyerReview,
      where: r.reviewer_id == ^user_id and (r.status == :active or r.removed_by_admin),
      select: r.order_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  # ---------------------------------------------------------------------------
  # Update — by the writer, within the edit window (see "Who is acting")
  #
  # Each takes the review as the page has it, but uses only its id: the
  # review is read again, locked, and the change decided from that.
  # ---------------------------------------------------------------------------

  def update_vendor_review(scope, %VendorReview{} = review, attrs) do
    change_review(scope, VendorReview, review.id, [:writer], fn locked, _role ->
      locked |> VendorReview.changeset(attrs) |> Repo.update()
    end)
  end

  # Also refused for a removed artist (see create_buyer_review/3).
  def update_buyer_review(scope, %BuyerReview{} = review, attrs) do
    change_review(scope, BuyerReview, review.id, [:writer], fn locked, _role ->
      locked |> BuyerReview.changeset(attrs) |> Repo.update()
    end)
  end

  def update_product_review(scope, %ProductReview{} = review, attrs) do
    change_review(scope, ProductReview, review.id, [:writer], fn locked, _role ->
      locked |> ProductReview.changeset(attrs) |> Repo.update()
    end)
  end

  # ---------------------------------------------------------------------------
  # Soft delete — the day-to-day path. A status flip, not a real Repo.delete,
  # so an admin can still see removed reviews and create_*_review can
  # revive one if the same reviewer writes again for the same order.
  #
  # By the writer within the edit window, or by an admin at any time.
  # ---------------------------------------------------------------------------

  def soft_delete_vendor_review(scope, %VendorReview{} = review) do
    change_review(scope, VendorReview, review.id, [:writer, :admin], fn locked, role ->
      remove_review(locked, role)
    end)
  end

  # A removed artist can't delete their review of a buyer (as for
  # create_buyer_review/3); an admin still can.
  def soft_delete_buyer_review(scope, %BuyerReview{} = review) do
    change_review(scope, BuyerReview, review.id, [:writer, :admin], fn locked, role ->
      remove_review(locked, role)
    end)
  end

  def soft_delete_product_review(scope, %ProductReview{} = review) do
    change_review(scope, ProductReview, review.id, [:writer, :admin], fn locked, role ->
      remove_review(locked, role)
    end)
  end

  # The soft delete itself: status :removed, and marked if an admin did
  # it, so the writer can't write it again (see "Who is acting").
  defp remove_review(%schema{} = review, role) do
    review
    |> schema.status_changeset(%{status: :removed})
    |> Ecto.Changeset.put_change(:removed_by_admin, role == :admin)
    |> Repo.update()
  end

  # Runs `change` on the review of kind `schema` with this id, as it is
  # now, its row locked until the transaction ends, if the caller's role
  # is one of allowed_roles:
  #
  #   :writer - the person who writes this kind of review for its order
  #             (writer?/3); only while the review's edit window is open
  #   :admin  - an admin; at any time. An admin who is also the writer
  #             acts as an admin where admins are allowed.
  #
  # `change` gets the locked review and the role, and returns
  # {:ok, review} or {:error, reason}. Returns what `change` returned, or
  # {:error, :not_found} (no such review, or deleted meanwhile),
  # {:error, :unauthorized}, {:error, :artist_removed} or
  # {:error, :edit_window_expired}.
  #
  # Lock order: for a review of a buyer by its writer, the artist's row
  # is share-locked (the removed check) before the review's row is
  # locked, so the order and artist are read first without a lock.
  defp change_review(scope, schema, review_id, allowed_roles, change) do
    Repo.transact(fn ->
      with {:ok, order} <- order_of_review(schema, review_id),
           {:ok, role} <- role_for_change(scope, order, schema, allowed_roles),
           :ok <- refuse_removed_writer(role, schema, order),
           {:ok, locked} <- lock_active_review(schema, review_id),
           :ok <- check_edit_window(role, locked) do
        change.(locked, role)
      end
    end)
  end

  # The order a review belongs to (order_id never changes), or
  # {:error, :not_found} if the review or the order doesn't exist.
  defp order_of_review(schema, review_id) do
    order =
      case Repo.get(schema, review_id) do
        nil -> nil
        review -> Repo.get(Order, review.order_id)
      end

    if order, do: {:ok, order}, else: {:error, :not_found}
  end

  defp role_for_change(scope, order, schema, allowed_roles) do
    cond do
      :admin in allowed_roles and Scope.admin?(scope) -> {:ok, :admin}
      :writer in allowed_roles and writer?(scope, order, schema) -> {:ok, :writer}
      true -> {:error, :unauthorized}
    end
  end

  # Only the writer of a review of a buyer is an artist, who may have
  # been removed; an admin is let through.
  defp refuse_removed_writer(:writer, BuyerReview, order),
    do: refuse_removed_artist(order.artist_id)

  defp refuse_removed_writer(_role, _schema, _order), do: :ok

  # The review as it is now, locked until the transaction ends; a deleted
  # one (status :removed) counts as not found.
  defp lock_active_review(schema, review_id) do
    review =
      from(r in schema, where: r.id == ^review_id and r.status == :active, lock: "FOR UPDATE")
      |> Repo.one()

    if review, do: {:ok, review}, else: {:error, :not_found}
  end

  defp check_edit_window(:admin, _review), do: :ok

  defp check_edit_window(:writer, review) do
    if within_edit_window?(review), do: :ok, else: {:error, :edit_window_expired}
  end

  # ---------------------------------------------------------------------------
  # Hard delete — the narrow, exceptional path (dev/testing, or content an
  # admin wants truly gone rather than just hidden). Takes no scope and has
  # no edit-window gate: no page calls these, only an admin from the
  # console and the tests (see "Who is acting"). Matches every other
  # entity's hard_delete_<entity>/1 shape (CLAUDE.md).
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
  What the pages say about a review an admin has deleted
  (`{:error, :removed_by_admin}`): it can't be written again.
  """
  def removed_by_admin_message do
    "This review was removed by the site's team, so it can't be written again. " <>
      "If you think this is a mistake, please contact us."
  end

  @doc """
  What the pages say when a new review is refused because one has been
  written meanwhile (`{:error, :already_reviewed}`), e.g. in another tab.
  """
  def already_reviewed_message do
    "You have already written this review. Please reload the page to see or change it."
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
