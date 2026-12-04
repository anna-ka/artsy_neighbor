defmodule ArtsyNeighbor.ReviewsTest do
  use ArtsyNeighbor.DataCase

  alias ArtsyNeighbor.Reviews
  alias ArtsyNeighbor.Reviews.Flag
  alias ArtsyNeighbor.Reviews.VendorReview
  alias ArtsyNeighbor.Reviews.BuyerReview
  alias ArtsyNeighbor.Reviews.ProductReview
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Repo

  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighbor.OrdersFixtures
  import ArtsyNeighbor.ReviewsFixtures

  # ---------------------------------------------------------------------------
  # pending_reviews_of_vendor_count/1
  # ---------------------------------------------------------------------------
  describe "pending_reviews_of_vendor_count/1" do
    test "completed order in window, no review, returns 1" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(3)

      assert Reviews.pending_reviews_of_vendor_count(buyer.id) == 1
      assert order.id
    end

    test "completed order in window, review already submitted, returns 0" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(3)

      vendor_review_fixture(%{
        order_id: order.id,
        reviewer_id: buyer.id,
        artist_id: artist.id
      })

      assert Reviews.pending_reviews_of_vendor_count(buyer.id) == 0
    end

    test "completed order whose review window is over, returns 0" do
      buyer = user_fixture()
      artist = artist_fixture()

      order_fixture(buyer_id: buyer.id, artist_id: artist.id)
      |> complete_order(review_window_over_days())

      assert Reviews.pending_reviews_of_vendor_count(buyer.id) == 0
    end

    test "order is confirmed (not completed), returns 0" do
      buyer = user_fixture()
      artist = artist_fixture()
      order_fixture(buyer_id: buyer.id, artist_id: artist.id, status: :confirmed)

      assert Reviews.pending_reviews_of_vendor_count(buyer.id) == 0
    end

    test "two completed orders, one reviewed, returns 1" do
      buyer = user_fixture()
      artist = artist_fixture()

      reviewed_order =
        order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(2)

      order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(4)

      vendor_review_fixture(%{
        order_id: reviewed_order.id,
        reviewer_id: buyer.id,
        artist_id: artist.id
      })

      assert Reviews.pending_reviews_of_vendor_count(buyer.id) == 1
    end
  end

  # ---------------------------------------------------------------------------
  # pending_reviews_of_buyer_count/1
  # ---------------------------------------------------------------------------
  describe "pending_reviews_of_buyer_count/1" do
    test "vendor's completed sale in window, no BuyerReview, returns 1" do
      buyer = user_fixture()
      artist = artist_fixture()
      order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(3)

      assert Reviews.pending_reviews_of_buyer_count(artist.user_id) == 1
    end

    test "vendor already submitted BuyerReview, returns 0" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(3)

      buyer_review_fixture(%{
        order_id: order.id,
        reviewer_id: artist.user_id,
        buyer_id: buyer.id
      })

      assert Reviews.pending_reviews_of_buyer_count(artist.user_id) == 0
    end

    test "sale whose review window is over, returns 0" do
      buyer = user_fixture()
      artist = artist_fixture()

      order_fixture(buyer_id: buyer.id, artist_id: artist.id)
      |> complete_order(review_window_over_days())

      assert Reviews.pending_reviews_of_buyer_count(artist.user_id) == 0
    end

    test "order belongs to a different vendor, returns 0" do
      buyer = user_fixture()
      artist = artist_fixture()
      other_artist = artist_fixture()
      order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(3)

      assert Reviews.pending_reviews_of_buyer_count(other_artist.user_id) == 0
    end
  end

  # ---------------------------------------------------------------------------
  # update_*/2 and soft_delete_*/2 — 30-day edit window
  # ---------------------------------------------------------------------------
  describe "update_vendor_review/2 and soft_delete_vendor_review/2 edit window" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      %{review: review}
    end

    test "update within 30 days succeeds", %{review: review} do
      assert {:ok, updated} = Reviews.update_vendor_review(review, %{stars: 3})
      assert updated.stars == 3
    end

    test "update after 30 days is refused", %{review: review} do
      review = backdate_submission(review, 31)
      assert Reviews.update_vendor_review(review, %{stars: 3}) == {:error, :edit_window_expired}
    end

    test "soft delete within 30 days succeeds and sets status to :removed, not a real delete", %{
      review: review
    } do
      assert {:ok, removed} = Reviews.soft_delete_vendor_review(review)
      assert removed.status == :removed
      assert Repo.get(VendorReview, review.id)
    end

    test "soft delete after 30 days is refused", %{review: review} do
      review = backdate_submission(review, 31)
      assert Reviews.soft_delete_vendor_review(review) == {:error, :edit_window_expired}
    end

    test "soft delete after 30 days with admin: true overrides the window", %{review: review} do
      review = backdate_submission(review, 31)
      assert {:ok, removed} = Reviews.soft_delete_vendor_review(review, admin: true)
      assert removed.status == :removed
    end
  end

  describe "update_buyer_review/2 and soft_delete_buyer_review/2 edit window" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      %{review: review}
    end

    test "update within 30 days succeeds", %{review: review} do
      assert {:ok, updated} = Reviews.update_buyer_review(review, %{stars: 3})
      assert updated.stars == 3
    end

    test "update after 30 days is refused", %{review: review} do
      review = backdate_submission(review, 31)
      assert Reviews.update_buyer_review(review, %{stars: 3}) == {:error, :edit_window_expired}
    end

    test "soft delete within 30 days succeeds and sets status to :removed, not a real delete", %{
      review: review
    } do
      assert {:ok, removed} = Reviews.soft_delete_buyer_review(review)
      assert removed.status == :removed
      assert Repo.get(BuyerReview, review.id)
    end

    test "soft delete after 30 days is refused", %{review: review} do
      review = backdate_submission(review, 31)
      assert Reviews.soft_delete_buyer_review(review) == {:error, :edit_window_expired}
    end

    test "soft delete after 30 days with admin: true overrides the window", %{review: review} do
      review = backdate_submission(review, 31)
      assert {:ok, removed} = Reviews.soft_delete_buyer_review(review, admin: true)
      assert removed.status == :removed
    end
  end

  describe "update_product_review/2 and soft_delete_product_review/2 edit window" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        product_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          product_id: product.id
        })

      %{review: review}
    end

    test "update within 30 days succeeds", %{review: review} do
      assert {:ok, updated} = Reviews.update_product_review(review, %{stars: 3})
      assert updated.stars == 3
    end

    test "update after 30 days is refused", %{review: review} do
      review = backdate_submission(review, 31)
      assert Reviews.update_product_review(review, %{stars: 3}) == {:error, :edit_window_expired}
    end

    test "soft delete within 30 days succeeds and sets status to :removed, not a real delete", %{
      review: review
    } do
      assert {:ok, removed} = Reviews.soft_delete_product_review(review)
      assert removed.status == :removed
      assert Repo.get(ProductReview, review.id)
    end

    test "soft delete after 30 days is refused", %{review: review} do
      review = backdate_submission(review, 31)
      assert Reviews.soft_delete_product_review(review) == {:error, :edit_window_expired}
    end

    test "soft delete after 30 days with admin: true overrides the window", %{review: review} do
      review = backdate_submission(review, 31)
      assert {:ok, removed} = Reviews.soft_delete_product_review(review, admin: true)
      assert removed.status == :removed
    end
  end

  # ---------------------------------------------------------------------------
  # hard_delete_vendor_review/1, hard_delete_buyer_review/1,
  # hard_delete_product_review/1 — flag cleanup. Flag.subject_id is a
  # polymorphic reference with no real DB FK, so hard-deleting a review has
  # to clean up matching flags by hand — same class of cleanup as
  # Products.hard_delete_product/1.
  # ---------------------------------------------------------------------------
  describe "hard delete removes the row and cleans up flags reporting the review" do
    setup do
      buyer = user_fixture()
      reporter = user_fixture()
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      %{buyer: buyer, reporter: reporter, artist: artist, product: product, order: order}
    end

    test "hard_delete_vendor_review/1 removes the row and a flag reporting it", %{
      buyer: buyer,
      reporter: reporter,
      artist: artist,
      order: order
    } do
      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      {:ok, flag} =
        Reviews.create_flag(%{
          subject_type: "vendor_review_of",
          subject_id: review.id,
          reason: "This review looks fake and possibly defamatory.",
          reporter_id: reporter.id
        })

      {:ok, _} = Reviews.hard_delete_vendor_review(review)

      assert Repo.get(VendorReview, review.id) == nil
      assert Repo.get(Flag, flag.id) == nil
    end

    test "hard_delete_buyer_review/1 removes the row and a flag reporting it", %{
      buyer: buyer,
      reporter: reporter,
      artist: artist,
      order: order
    } do
      review =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      {:ok, flag} =
        Reviews.create_flag(%{
          subject_type: "buyer_review_of",
          subject_id: review.id,
          reason: "This review looks fake and possibly defamatory.",
          reporter_id: reporter.id
        })

      {:ok, _} = Reviews.hard_delete_buyer_review(review)

      assert Repo.get(BuyerReview, review.id) == nil
      assert Repo.get(Flag, flag.id) == nil
    end

    test "hard_delete_product_review/1 removes the row and a flag reporting it", %{
      buyer: buyer,
      reporter: reporter,
      product: product,
      order: order
    } do
      review =
        product_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          product_id: product.id
        })

      {:ok, flag} =
        Reviews.create_flag(%{
          subject_type: "product_review_of",
          subject_id: review.id,
          reason: "This review looks fake and possibly defamatory.",
          reporter_id: reporter.id
        })

      {:ok, _} = Reviews.hard_delete_product_review(review)

      assert Repo.get(ProductReview, review.id) == nil
      assert Repo.get(Flag, flag.id) == nil
    end

    test "hard-deleting one review's flag does not affect a flag on an unrelated review", %{
      buyer: buyer,
      reporter: reporter,
      artist: artist,
      order: order
    } do
      review_a =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      other_buyer = user_fixture()
      other_artist = artist_fixture()

      other_order =
        order_fixture(buyer_id: other_buyer.id, artist_id: other_artist.id) |> complete_order(1)

      review_b =
        vendor_review_fixture(%{
          order_id: other_order.id,
          reviewer_id: other_buyer.id,
          artist_id: other_artist.id
        })

      {:ok, unrelated_flag} =
        Reviews.create_flag(%{
          subject_type: "vendor_review_of",
          subject_id: review_b.id,
          reason: "Unrelated flag on a different vendor review entirely.",
          reporter_id: reporter.id
        })

      {:ok, _} = Reviews.hard_delete_vendor_review(review_a)

      assert Repo.get(Flag, unrelated_flag.id) != nil
    end
  end

  # ---------------------------------------------------------------------------
  # soft_delete_*_review/2 + create_*_review/1 — resubmit revives a removed
  # row, and get_*_for_order/list/avg functions no longer see :removed rows.
  # ---------------------------------------------------------------------------
  describe "soft-deleted reviews are invisible to reads, and resubmitting revives them" do
    test "get_vendor_review_for_order/1 returns nil once soft-deleted" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      assert Reviews.get_vendor_review_for_order(order.id).id == review.id
      {:ok, _} = Reviews.soft_delete_vendor_review(review)
      assert Reviews.get_vendor_review_for_order(order.id) == nil
    end

    test "create_vendor_review/1 revives a soft-deleted row instead of inserting a new one" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      {:ok, _} = Reviews.soft_delete_vendor_review(review)

      assert {:ok, revived} =
               Reviews.create_vendor_review(%{
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 artist_id: artist.id,
                 stars: 2,
                 body: "actually it was fine"
               })

      assert revived.id == review.id
      assert revived.status == :active
      assert revived.stars == 2
      assert Repo.aggregate(VendorReview, :count, :id) == 1
    end

    test "create_product_review/1 revives a soft-deleted row for the same order+product" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        product_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          product_id: product.id
        })

      {:ok, _} = Reviews.soft_delete_product_review(review)

      assert {:ok, revived} =
               Reviews.create_product_review(%{
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 product_id: product.id,
                 stars: 4,
                 body: "changed my mind"
               })

      assert revived.id == review.id
      assert revived.status == :active
      assert Repo.aggregate(ProductReview, :count, :id) == 1
    end

    test "reviewed_order_ids_as_buyer/1 no longer counts an order once its review is soft-deleted" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      assert MapSet.member?(Reviews.reviewed_order_ids_as_buyer(buyer.id), order.id)
      {:ok, _} = Reviews.soft_delete_vendor_review(review)
      refute MapSet.member?(Reviews.reviewed_order_ids_as_buyer(buyer.id), order.id)
    end
  end

  # ---------------------------------------------------------------------------
  # Deleting one's own review doesn't hide the other side's again
  # ---------------------------------------------------------------------------
  describe "a deleted review still counts as written" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(2)
      %{buyer: buyer, artist: artist, product: product, order: order}
    end

    test "vendor_review_written?/1 and buyer_review_written?/1", %{
      buyer: buyer,
      artist: artist,
      order: order
    } do
      refute Reviews.vendor_review_written?(order.id)
      refute Reviews.buyer_review_written?(order.id)

      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      br =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      {:ok, _} = Reviews.soft_delete_vendor_review(vr)
      {:ok, _} = Reviews.soft_delete_buyer_review(br)

      assert Reviews.vendor_review_written?(order.id)
      assert Reviews.buyer_review_written?(order.id)
    end

    test "the buyer's review of the artist stays public when the artist deletes theirs", %{
      buyer: buyer,
      artist: artist,
      order: order
    } do
      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      br =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      {:ok, _} = Reviews.soft_delete_buyer_review(br)

      ids = Enum.map(Reviews.list_vendor_reviews_for_artist(artist.id), fn r -> r.id end)
      assert ids == [vr.id]
      assert Reviews.vendor_review_summary(artist.id) == %{count: 1, average: 5.0}
    end

    test "the artist's review of the buyer stays visible when the buyer deletes theirs", %{
      buyer: buyer,
      artist: artist,
      order: order
    } do
      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      br =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id,
          stars: 2
        })

      {:ok, _} = Reviews.soft_delete_vendor_review(vr)

      ids = Enum.map(Reviews.list_buyer_reviews_for_user(buyer.id), fn r -> r.id end)
      assert ids == [br.id]
      assert Reviews.avg_rating_for_buyer(buyer.id) == 2.0
    end

    test "a review of a work stays public when either side deletes their review", %{
      buyer: buyer,
      artist: artist,
      product: product,
      order: order
    } do
      pr =
        product_review_fixture(%{
          order_id: order.id,
          product_id: product.id,
          reviewer_id: buyer.id
        })

      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      br =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      {:ok, _} = Reviews.soft_delete_vendor_review(vr)
      {:ok, _} = Reviews.soft_delete_buyer_review(br)

      ids = Enum.map(Reviews.list_product_reviews_for_product(product.id), fn r -> r.id end)
      assert ids == [pr.id]
    end

    test "a deleted review itself is not shown", %{buyer: buyer, artist: artist, order: order} do
      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      buyer_review_fixture(%{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id})

      {:ok, _} = Reviews.soft_delete_vendor_review(vr)

      assert Reviews.list_vendor_reviews_for_artist(artist.id) == []
    end
  end

  # ---------------------------------------------------------------------------
  # list_vendor_reviews_for_artist/1
  # ---------------------------------------------------------------------------
  describe "list_vendor_reviews_for_artist/1" do
    test "both parties submitted, review is returned" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(2)

      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      buyer_review_fixture(%{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id})

      result = Reviews.list_vendor_reviews_for_artist(artist.id)
      assert Enum.map(result, & &1.id) == [vr.id]
    end

    test "only vendor submitted, window open, not returned" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(2)
      vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      assert Reviews.list_vendor_reviews_for_artist(artist.id) == []
    end

    test "only vendor submitted, window expired, is returned" do
      buyer = user_fixture()
      artist = artist_fixture()

      order =
        order_fixture(buyer_id: buyer.id, artist_id: artist.id)
        |> complete_order(review_window_over_days())

      vr =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      result = Reviews.list_vendor_reviews_for_artist(artist.id)
      assert Enum.map(result, & &1.id) == [vr.id]
    end

    test "review for a different artist, not returned" do
      buyer = user_fixture()
      artist = artist_fixture()
      other_artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(2)
      vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})
      buyer_review_fixture(%{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id})

      assert Reviews.list_vendor_reviews_for_artist(other_artist.id) == []
    end

    test "newest first, a page at a time with :limit and :offset" do
      artist = artist_fixture()

      # Visible because the review window is over; submitted 3, 2 and 1 days ago.
      [oldest, middle, newest] =
        for days_ago <- [3, 2, 1] do
          buyer = user_fixture()

          order =
            order_fixture(buyer_id: buyer.id, artist_id: artist.id)
            |> complete_order(review_window_over_days())

          vendor_review_fixture(%{
            order_id: order.id,
            reviewer_id: buyer.id,
            artist_id: artist.id
          })
          |> backdate_submission(days_ago)
        end

      ids = fn reviews -> Enum.map(reviews, fn review -> review.id end) end

      assert ids.(Reviews.list_vendor_reviews_for_artist(artist.id)) ==
               [newest.id, middle.id, oldest.id]

      assert ids.(Reviews.list_vendor_reviews_for_artist(artist.id, limit: 2)) ==
               [newest.id, middle.id]

      assert ids.(Reviews.list_vendor_reviews_for_artist(artist.id, limit: 2, offset: 2)) ==
               [oldest.id]
    end
  end

  # ---------------------------------------------------------------------------
  # The windows: review_window_open?/1, days_remaining_in_window/1,
  # within_edit_window?/1
  # ---------------------------------------------------------------------------
  describe "the review window" do
    defp order_completed_days_ago(days) do
      order_fixture(buyer_id: user_fixture().id, artist_id: artist_fixture().id)
      |> complete_order(days)
    end

    test "an order that isn't completed has no window" do
      refute Reviews.review_window_open?(%{completed_at: nil})
      assert Reviews.days_remaining_in_window(%{completed_at: nil}) == 0
      assert Reviews.review_window_closes_at(%{completed_at: nil}) == nil
    end

    test "open just after completion, with the whole window left" do
      order = order_completed_days_ago(0)

      assert Reviews.review_window_open?(order)
      assert Reviews.days_remaining_in_window(order) == Reviews.review_window_days()
    end

    test "on its last day, still open, with 1 day left" do
      order = order_completed_days_ago(Reviews.review_window_days() - 1)

      assert Reviews.review_window_open?(order)
      assert Reviews.days_remaining_in_window(order) == 1
    end

    test "closed exactly when the window's days are over (boundary)" do
      order = order_completed_days_ago(Reviews.review_window_days())

      refute Reviews.review_window_open?(order)
      assert Reviews.days_remaining_in_window(order) == 0
    end

    test "the queries agree with review_window_open?/1 at the boundary" do
      buyer = user_fixture()
      artist = artist_fixture()

      # Completed exactly the window's days ago: closed, so not pending
      # any more, and a one-sided review is public.
      order =
        order_fixture(buyer_id: buyer.id, artist_id: artist.id)
        |> complete_order(Reviews.review_window_days())

      refute Reviews.review_window_open?(order)
      assert Reviews.pending_reviews_of_vendor_count(buyer.id) == 0
      assert Reviews.pending_reviews_of_buyer_count(artist.user_id) == 0

      vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})
      assert length(Reviews.list_vendor_reviews_for_artist(artist.id)) == 1
    end
  end

  describe "the edit window" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      %{review: review}
    end

    test "open on the last day", %{review: review} do
      review = backdate_submission(review, Reviews.edit_window_days() - 1)
      assert Reviews.within_edit_window?(review)
    end

    test "closed exactly when the window's days are over (boundary)", %{review: review} do
      review = backdate_submission(review, Reviews.edit_window_days())
      refute Reviews.within_edit_window?(review)
    end

    test "edit_window_closes_at/1 is the submission plus the window", %{review: review} do
      assert Reviews.edit_window_closes_at(review) ==
               DateTime.add(review.submitted_at, Reviews.edit_window_days(), :day)
    end
  end

  # ---------------------------------------------------------------------------
  # reviewed_order_ids_as_buyer/1 and reviewed_order_ids_as_vendor/1
  # ---------------------------------------------------------------------------
  describe "reviewed_order_ids_as_buyer/1" do
    test "returns a MapSet containing orders the user has reviewed" do
      buyer = user_fixture()
      artist = artist_fixture()
      order1 = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)
      order2 = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(2)

      vendor_review_fixture(%{order_id: order1.id, reviewer_id: buyer.id, artist_id: artist.id})
      vendor_review_fixture(%{order_id: order2.id, reviewer_id: buyer.id, artist_id: artist.id})

      result = Reviews.reviewed_order_ids_as_buyer(buyer.id)
      assert %MapSet{} = result
      assert MapSet.equal?(result, MapSet.new([order1.id, order2.id]))
    end

    test "user has reviewed nothing, returns empty MapSet" do
      buyer = user_fixture()
      assert Reviews.reviewed_order_ids_as_buyer(buyer.id) == MapSet.new()
    end

    test "another user's reviews are not included" do
      buyer = user_fixture()
      other_buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)
      vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      assert Reviews.reviewed_order_ids_as_buyer(other_buyer.id) == MapSet.new()
    end
  end

  describe "reviewed_order_ids_as_vendor/1" do
    test "returns a MapSet containing orders the vendor has reviewed" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)
      buyer_review_fixture(%{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id})

      result = Reviews.reviewed_order_ids_as_vendor(artist.user_id)
      assert %MapSet{} = result
      assert MapSet.equal?(result, MapSet.new([order.id]))
    end
  end

  # ---------------------------------------------------------------------------
  # create_vendor_review/1
  # ---------------------------------------------------------------------------
  describe "create_vendor_review/1" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)
      %{buyer: buyer, artist: artist, order: order}
    end

    test "valid attrs returns {:ok, review} with submitted_at set", %{
      buyer: buyer,
      artist: artist,
      order: order
    } do
      assert {:ok, review} =
               Reviews.create_vendor_review(%{
                 stars: 4,
                 body: "Lovely",
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 artist_id: artist.id
               })

      assert review.submitted_at
    end

    test "missing required field returns {:error, changeset}", %{
      buyer: buyer,
      artist: artist,
      order: order
    } do
      assert {:error, changeset} =
               Reviews.create_vendor_review(%{
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 artist_id: artist.id
               })

      refute changeset.valid?
    end

    test "missing order_id (the revive lookup's own key) returns {:error, changeset}, not a crash",
         %{buyer: buyer, artist: artist} do
      assert {:error, changeset} =
               Reviews.create_vendor_review(%{
                 stars: 4,
                 reviewer_id: buyer.id,
                 artist_id: artist.id
               })

      refute changeset.valid?
    end

    test "stars out of range returns validation error", %{
      buyer: buyer,
      artist: artist,
      order: order
    } do
      assert {:error, changeset} =
               Reviews.create_vendor_review(%{
                 stars: 0,
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 artist_id: artist.id
               })

      refute changeset.valid?

      assert {:error, changeset} =
               Reviews.create_vendor_review(%{
                 stars: 6,
                 order_id: order.id,
                 reviewer_id: buyer.id,
                 artist_id: artist.id
               })

      refute changeset.valid?
    end
  end

  # ---------------------------------------------------------------------------
  # vendor_review_summary/1
  # ---------------------------------------------------------------------------
  describe "vendor_review_summary/1" do
    test "counts and averages the visible reviews only" do
      artist = artist_fixture()

      over = review_window_over_days()

      for {stars, completed_days_ago} <- [{5, over}, {4, over}, {4, over}, {1, 2}] do
        buyer = user_fixture()

        order =
          order_fixture(buyer_id: buyer.id, artist_id: artist.id)
          |> complete_order(completed_days_ago)

        vendor_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          artist_id: artist.id,
          stars: stars
        })
      end

      # The 1-star review is still in its review window: (5 + 4 + 4) / 3 = 4.33
      assert Reviews.vendor_review_summary(artist.id) == %{count: 3, average: 4.3}
    end

    test "no visible reviews" do
      artist = artist_fixture()
      assert Reviews.vendor_review_summary(artist.id) == %{count: 0, average: nil}
    end
  end

  # ---------------------------------------------------------------------------
  # product_review_summary/1 and list_product_reviews_for_product/1
  # ---------------------------------------------------------------------------
  describe "product_review_summary/1 and list_product_reviews_for_product/1" do
    test "count, average and list include the visible reviews only" do
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})

      over = review_window_over_days()

      for {stars, completed_days_ago} <- [{5, over}, {4, over}, {1, 2}] do
        buyer = user_fixture()

        order =
          order_fixture(buyer_id: buyer.id, artist_id: artist.id)
          |> complete_order(completed_days_ago)

        product_review_fixture(%{
          order_id: order.id,
          product_id: product.id,
          reviewer_id: buyer.id,
          stars: stars
        })
      end

      # The 1-star review is still in its review window: (5 + 4) / 2 = 4.5
      assert Reviews.product_review_summary(product.id) == %{count: 2, average: 4.5}

      reviews = Reviews.list_product_reviews_for_product(product.id)
      assert Enum.sort(Enum.map(reviews, fn review -> review.stars end)) == [4, 5]
      # The reviewer is loaded, for their name.
      assert Enum.all?(reviews, fn review -> review.reviewer.username != nil end)
    end

    test "no visible reviews" do
      product = product_fixture()

      assert Reviews.product_review_summary(product.id) == %{count: 0, average: nil}
      assert Reviews.list_product_reviews_for_product(product.id) == []
    end
  end

  # ---------------------------------------------------------------------------
  # avg_rating_for_artist/1
  # ---------------------------------------------------------------------------
  describe "avg_rating_for_artist/1" do
    test "averages stars across visible reviews only" do
      buyer1 = user_fixture()
      buyer2 = user_fixture()
      artist = artist_fixture()

      order1 = order_fixture(buyer_id: buyer1.id, artist_id: artist.id) |> complete_order(2)

      vendor_review_fixture(%{
        order_id: order1.id,
        reviewer_id: buyer1.id,
        artist_id: artist.id,
        stars: 4
      })

      buyer_review_fixture(%{
        order_id: order1.id,
        reviewer_id: artist.user_id,
        buyer_id: buyer1.id
      })

      order2 = order_fixture(buyer_id: buyer2.id, artist_id: artist.id) |> complete_order(2)

      vendor_review_fixture(%{
        order_id: order2.id,
        reviewer_id: buyer2.id,
        artist_id: artist.id,
        stars: 2
      })

      buyer_review_fixture(%{
        order_id: order2.id,
        reviewer_id: artist.user_id,
        buyer_id: buyer2.id
      })

      assert Reviews.avg_rating_for_artist(artist.id) == 3.0
    end

    test "no visible reviews returns nil" do
      artist = artist_fixture()
      assert Reviews.avg_rating_for_artist(artist.id) == nil
    end

    test "review not yet visible (blind window) is not counted" do
      buyer1 = user_fixture()
      buyer2 = user_fixture()
      artist = artist_fixture()

      order1 = order_fixture(buyer_id: buyer1.id, artist_id: artist.id) |> complete_order(2)

      vendor_review_fixture(%{
        order_id: order1.id,
        reviewer_id: buyer1.id,
        artist_id: artist.id,
        stars: 4
      })

      buyer_review_fixture(%{
        order_id: order1.id,
        reviewer_id: artist.user_id,
        buyer_id: buyer1.id
      })

      # Not yet visible: only the vendor side has submitted, window still open.
      order2 = order_fixture(buyer_id: buyer2.id, artist_id: artist.id) |> complete_order(2)

      vendor_review_fixture(%{
        order_id: order2.id,
        reviewer_id: buyer2.id,
        artist_id: artist.id,
        stars: 1
      })

      assert Reviews.avg_rating_for_artist(artist.id) == 4.0
    end
  end

  # ---------------------------------------------------------------------------
  # Conversations.get_or_create_system_conversation/1
  # ---------------------------------------------------------------------------
  describe "Conversations.get_or_create_system_conversation/1" do
    test "first call creates and returns {:ok, conversation}" do
      user = user_fixture()
      assert {:ok, conversation} = Conversations.get_or_create_system_conversation(user.id)
      assert conversation.conversation_type == :system
      assert conversation.user_id == user.id
    end

    test "second call for same user returns the same conversation" do
      user = user_fixture()
      {:ok, first} = Conversations.get_or_create_system_conversation(user.id)
      {:ok, second} = Conversations.get_or_create_system_conversation(user.id)

      assert first.id == second.id
    end

    test "two different users get two different conversations" do
      user1 = user_fixture()
      user2 = user_fixture()
      {:ok, conv1} = Conversations.get_or_create_system_conversation(user1.id)
      {:ok, conv2} = Conversations.get_or_create_system_conversation(user2.id)

      assert conv1.id != conv2.id
    end
  end

  # ---------------------------------------------------------------------------
  # create_flag/1
  # ---------------------------------------------------------------------------
  describe "create_flag/1" do
    test "a valid vendor flag succeeds" do
      reporter = user_fixture()
      artist = artist_fixture()

      assert {:ok, flag} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: "This vendor never showed up for the scheduled pickup.",
                 reporter_id: reporter.id
               })

      assert flag.status == :pending
    end

    test "a valid buyer flag succeeds" do
      reporter = user_fixture()
      buyer = user_fixture()

      assert {:ok, _flag} =
               Reviews.create_flag(%{
                 subject_type: "buyer",
                 subject_id: buyer.id,
                 reason: "This buyer was abusive in messages during pickup.",
                 reporter_id: reporter.id
               })
    end

    test "a valid product flag succeeds — regression guard for the \"product\" subject type" do
      reporter = user_fixture()
      product = product_fixture()

      assert {:ok, flag} =
               Reviews.create_flag(%{
                 subject_type: "product",
                 subject_id: product.id,
                 reason: "This listing appears to be selling something illegal.",
                 reporter_id: reporter.id
               })

      assert flag.subject_type == "product"
    end

    test "an invalid subject_type is rejected" do
      reporter = user_fixture()

      assert {:error, changeset} =
               Reviews.create_flag(%{
                 subject_type: "not_a_real_type",
                 subject_id: 1,
                 reason: "This should not be accepted by the changeset.",
                 reporter_id: reporter.id
               })

      assert "must be one of: vendor, buyer, product, vendor_review_of, buyer_review_of, product_review_of" in errors_on(
               changeset
             ).subject_type
    end

    test "reason under 20 characters is rejected" do
      reporter = user_fixture()
      artist = artist_fixture()

      assert {:error, changeset} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: String.duplicate("a", 19),
                 reporter_id: reporter.id
               })

      assert "please describe your concern in at least 20 characters" in errors_on(changeset).reason
    end

    test "reason at exactly 20 characters is accepted" do
      reporter = user_fixture()
      artist = artist_fixture()

      assert {:ok, _flag} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: String.duplicate("a", 20),
                 reporter_id: reporter.id
               })
    end

    test "reason over 1000 characters is rejected" do
      reporter = user_fixture()
      artist = artist_fixture()

      assert {:error, changeset} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: String.duplicate("a", 1001),
                 reporter_id: reporter.id
               })

      assert changeset.errors[:reason]
    end

    test "a second pending flag from the same reporter on the same subject is rejected" do
      reporter = user_fixture()
      artist = artist_fixture()

      flag_fixture(%{subject_id: artist.id, reporter_id: reporter.id})

      assert {:error, changeset} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: "Filing a second report on the exact same vendor.",
                 reporter_id: reporter.id
               })

      assert "you have already flagged this" in errors_on(changeset).reporter_id
    end

    test "a different reporter flagging the same subject succeeds" do
      artist = artist_fixture()
      first_reporter = user_fixture()
      second_reporter = user_fixture()

      flag_fixture(%{subject_id: artist.id, reporter_id: first_reporter.id})

      assert {:ok, _flag} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: "A completely different reporter's account of events.",
                 reporter_id: second_reporter.id
               })
    end

    test "once the first flag is resolved, the same reporter can flag the same subject again" do
      reporter = user_fixture()
      admin = user_fixture()
      artist = artist_fixture()

      first_flag = flag_fixture(%{subject_id: artist.id, reporter_id: reporter.id})
      {:ok, _resolved} = Reviews.resolve_flag(first_flag, admin.id)

      assert {:ok, second_flag} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist.id,
                 reason: "Filing again since the first report was already resolved.",
                 reporter_id: reporter.id
               })

      assert second_flag.status == :pending
    end
  end

  # ---------------------------------------------------------------------------
  # pending_flag_from/3
  # ---------------------------------------------------------------------------
  describe "pending_flag_from/3" do
    test "returns the pending flag when one exists" do
      reporter = user_fixture()
      artist = artist_fixture()
      flag = flag_fixture(%{subject_id: artist.id, reporter_id: reporter.id})

      result = Reviews.pending_flag_from(reporter.id, "vendor", artist.id)

      assert result.id == flag.id
    end

    test "returns nil when no flag exists" do
      reporter = user_fixture()
      artist = artist_fixture()

      assert Reviews.pending_flag_from(reporter.id, "vendor", artist.id) == nil
    end

    test "returns nil when the only flag on the subject is already resolved" do
      reporter = user_fixture()
      admin = user_fixture()
      artist = artist_fixture()

      flag = flag_fixture(%{subject_id: artist.id, reporter_id: reporter.id})
      {:ok, _} = Reviews.resolve_flag(flag, admin.id)

      assert Reviews.pending_flag_from(reporter.id, "vendor", artist.id) == nil
    end
  end

  # ---------------------------------------------------------------------------
  # resolve_subject/2
  # ---------------------------------------------------------------------------
  describe "resolve_subject/2" do
    test "\"vendor\" resolves to the artist" do
      artist = artist_fixture()

      assert {:ok, resolved} = Reviews.resolve_subject("vendor", artist.id)
      assert resolved.type == "vendor"
      assert resolved.record.id == artist.id
      assert resolved.display_name == artist.nickname
      assert resolved.owner_user_id == artist.user_id
    end

    test "\"buyer\" resolves to the user" do
      buyer = user_fixture()

      assert {:ok, resolved} = Reviews.resolve_subject("buyer", buyer.id)
      assert resolved.type == "buyer"
      assert resolved.record.id == buyer.id
      # The username, never the email (audit S-5).
      assert resolved.display_name == buyer.username
      assert resolved.owner_user_id == buyer.id
    end

    test "\"product\" resolves to the product, with the owning artist's user_id" do
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})

      assert {:ok, resolved} = Reviews.resolve_subject("product", product.id)
      assert resolved.type == "product"
      assert resolved.record.id == product.id
      assert resolved.display_name == product.title
      assert resolved.owner_user_id == artist.user_id
    end

    test "accepts a stringified id, e.g. as it arrives from a URL param" do
      artist = artist_fixture()
      assert {:ok, _resolved} = Reviews.resolve_subject("vendor", to_string(artist.id))
    end

    test "returns {:error, :not_found} for a nonexistent id" do
      assert Reviews.resolve_subject("vendor", 0) == {:error, :not_found}
      assert Reviews.resolve_subject("buyer", 0) == {:error, :not_found}
      assert Reviews.resolve_subject("product", 0) == {:error, :not_found}
    end

    test "returns {:error, :invalid_id} for a non-numeric id" do
      assert Reviews.resolve_subject("vendor", "not-a-number") == {:error, :invalid_id}
    end

    test "returns {:error, :unsupported_subject_type} for a genuinely unsupported subject_type" do
      artist = artist_fixture()
      assert Reviews.resolve_subject("garbage", artist.id) == {:error, :unsupported_subject_type}
      assert Reviews.resolve_subject("buyer", "") == {:error, :invalid_id}
    end

    # The three *_review_of types are handled for consistency, even though
    # no UI links to flagging a review yet (see CLAUDE.md) — reviews aren't
    # shown publicly anywhere, only to the two parties on that order.
    test "\"vendor_review_of\" resolves to the review, owned by its reviewer" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      assert {:ok, resolved} = Reviews.resolve_subject("vendor_review_of", review.id)
      assert resolved.type == "vendor_review_of"
      assert resolved.record.id == review.id
      assert resolved.display_name == "Review of #{artist.nickname}"
      assert resolved.owner_user_id == buyer.id
    end

    test "\"buyer_review_of\" resolves to the review, owned by its reviewer" do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      assert {:ok, resolved} = Reviews.resolve_subject("buyer_review_of", review.id)
      assert resolved.type == "buyer_review_of"
      assert resolved.record.id == review.id
      assert resolved.display_name == "Review of #{buyer.username}"
      assert resolved.owner_user_id == artist.user_id
    end

    test "\"product_review_of\" resolves to the review, owned by its reviewer" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        product_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          product_id: product.id
        })

      assert {:ok, resolved} = Reviews.resolve_subject("product_review_of", review.id)
      assert resolved.type == "product_review_of"
      assert resolved.record.id == review.id
      assert resolved.display_name == "Review of #{product.title}"
      assert resolved.owner_user_id == buyer.id
    end

    test "returns {:error, :not_found} for a nonexistent review id" do
      assert Reviews.resolve_subject("vendor_review_of", 0) == {:error, :not_found}
      assert Reviews.resolve_subject("buyer_review_of", 0) == {:error, :not_found}
      assert Reviews.resolve_subject("product_review_of", 0) == {:error, :not_found}
    end
  end

  # ---------------------------------------------------------------------------
  # may_report_buyer?/2 and may_report?/2 (who may open the report page)
  # ---------------------------------------------------------------------------

  describe "may_report_buyer?/2" do
    # A buyer and an artist with a conversation between them.
    defp buyer_and_artist do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conv} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      %{buyer: buyer, artist: artist, conv: Repo.preload(conv, :artist)}
    end

    test "false when the buyer has neither ordered from nor written to the artist" do
      %{buyer: buyer, artist: artist} = buyer_and_artist()
      # Things that don't count: an order and a message with others.
      order_fixture(%{buyer_id: buyer.id})
      order_fixture(%{artist_id: artist.id})
      other_artist = artist_fixture()
      {:ok, other} = Conversations.find_or_create_conversation(buyer.id, other_artist.id)
      other = Repo.preload(other, :artist)
      {:ok, _} = Conversations.create_message_event(other, buyer.id, :buyer, "Hi")

      refute Reviews.may_report_buyer?(artist.id, buyer.id)
    end

    test "true with an order from the buyer, in any status" do
      %{buyer: buyer, artist: artist} = buyer_and_artist()
      order_fixture(%{buyer_id: buyer.id, artist_id: artist.id, status: :cancelled})

      assert Reviews.may_report_buyer?(artist.id, buyer.id)
    end

    test "true with a message from the buyer, but not with one from the vendor only" do
      %{buyer: buyer, artist: artist, conv: conv} = buyer_and_artist()
      {:ok, _} = Conversations.create_message_event(conv, artist.user_id, :vendor, "Hi")
      refute Reviews.may_report_buyer?(artist.id, buyer.id)

      {:ok, _} = Conversations.create_message_event(conv, buyer.id, :buyer, "Hello")
      assert Reviews.may_report_buyer?(artist.id, buyer.id)
    end

    test "a message the buyer deleted still counts, in an archived conversation too" do
      %{buyer: buyer, artist: artist, conv: conv} = buyer_and_artist()
      {:ok, message} = Conversations.create_message_event(conv, buyer.id, :buyer, "Rude")
      {:ok, _} = Conversations.soft_delete_event(message, buyer.id)
      {:ok, _} = Conversations.soft_delete_conversation(conv)

      assert Reviews.may_report_buyer?(artist.id, buyer.id)
    end
  end

  describe "may_report?/2" do
    # Whether `user` may report the subject of this type and id, as the
    # report page asks it.
    defp may?(user, type, id) do
      {:ok, resolved} = Reviews.resolve_subject(type, id)
      Reviews.may_report?(ArtsyNeighbor.Accounts.Scope.for_user(user), resolved)
    end

    test "an artist: anyone if public; if hidden, only someone who has dealt with them" do
      public = artist_fixture()
      hidden = artist_fixture(%{status: :inactive})
      stranger = user_fixture()
      buyer = user_fixture()
      order_fixture(%{buyer_id: buyer.id, artist_id: hidden.id})
      writer = user_fixture()
      {:ok, _} = Conversations.find_or_create_conversation(writer.id, hidden.id)

      assert may?(stranger, "vendor", public.id)
      refute may?(stranger, "vendor", hidden.id)
      assert may?(buyer, "vendor", hidden.id)
      assert may?(writer, "vendor", hidden.id)
    end

    test "a buyer: never for someone without an artist profile" do
      buyer = user_fixture()
      stranger = user_fixture()

      refute may?(stranger, "buyer", buyer.id)
    end

    test "a work: anyone if public; a draft only for someone who bought it" do
      public = product_fixture()
      draft = product_fixture(%{status: :draft})
      stranger = user_fixture()
      buyer = user_fixture()
      order = order_fixture(%{buyer_id: buyer.id, artist_id: draft.artist_id})

      Repo.insert!(%ArtsyNeighbor.Orders.OrderItem{
        order_id: order.id,
        product_id: draft.id,
        quantity: 1,
        unit_price: Decimal.new("10.00"),
        product_title: draft.title
      })

      assert may?(stranger, "product", public.id)
      refute may?(stranger, "product", draft.id)
      assert may?(buyer, "product", draft.id)
    end

    test "a review of an artist: anyone once it is shown publicly; before, only the artist" do
      buyer = user_fixture()
      artist = artist_fixture()
      artist_user = Repo.get!(ArtsyNeighbor.Accounts.User, artist.user_id)
      stranger = user_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})

      # Not public yet: the artist hasn't reviewed the buyer, and the
      # review window isn't over.
      refute may?(stranger, "vendor_review_of", review.id)
      assert may?(artist_user, "vendor_review_of", review.id)

      buyer_review_fixture(%{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id})
      assert may?(stranger, "vendor_review_of", review.id)

      # A removed review: no one.
      {:ok, _} = Reviews.soft_delete_vendor_review(review)
      refute may?(stranger, "vendor_review_of", review.id)
      refute may?(artist_user, "vendor_review_of", review.id)
    end

    test "a review of a work: anyone once shown publicly; before, only the artist" do
      buyer = user_fixture()
      artist = artist_fixture()
      artist_user = Repo.get!(ArtsyNeighbor.Accounts.User, artist.user_id)
      product = product_fixture(%{artist_id: artist.id})
      stranger = user_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        product_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          product_id: product.id
        })

      refute may?(stranger, "product_review_of", review.id)
      assert may?(artist_user, "product_review_of", review.id)

      # Public once the two have reviewed each other.
      vendor_review_fixture(%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id})
      buyer_review_fixture(%{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id})
      assert may?(stranger, "product_review_of", review.id)
    end

    test "a review of a buyer (never public): only the buyer it is about" do
      buyer = user_fixture()
      artist = artist_fixture()
      stranger = user_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      review =
        buyer_review_fixture(%{
          order_id: order.id,
          reviewer_id: artist.user_id,
          buyer_id: buyer.id
        })

      assert may?(buyer, "buyer_review_of", review.id)
      refute may?(stranger, "buyer_review_of", review.id)
    end
  end

  # ---------------------------------------------------------------------------
  # get_flags_for/2
  # ---------------------------------------------------------------------------

  describe "get_flags_for/2" do
    test "returns flags matching subject_type and subject_id" do
      reporter = user_fixture()
      artist = artist_fixture()
      flag = flag_fixture(%{subject_id: artist.id, reporter_id: reporter.id})

      assert [result] = Reviews.get_flags_for("vendor", artist.id)
      assert result.id == flag.id
    end

    test "does not return flags for a different subject" do
      reporter = user_fixture()
      artist_a = artist_fixture()
      artist_b = artist_fixture()
      flag_fixture(%{subject_id: artist_b.id, reporter_id: reporter.id})

      assert Reviews.get_flags_for("vendor", artist_a.id) == []
    end
  end

  # ---------------------------------------------------------------------------
  # A removed artist and their reviews of buyers (audit S-8, 2026-12-02)
  # ---------------------------------------------------------------------------
  describe "an artist whose profile was removed" do
    setup do
      buyer = user_fixture()
      artist = artist_fixture()
      order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)
      %{buyer: buyer, artist: artist, order: order}
    end

    test "can't write, change or delete a review of a buyer; an admin can still delete it",
         %{buyer: buyer, artist: artist, order: order} do
      attrs = %{order_id: order.id, reviewer_id: artist.user_id, buyer_id: buyer.id}
      review = buyer_review_fixture(attrs)
      other_order = order_fixture(buyer_id: buyer.id, artist_id: artist.id) |> complete_order(1)

      {:ok, _} = ArtsyNeighbor.Artists.soft_delete_artist(artist)

      assert Reviews.create_buyer_review(
               %{attrs | order_id: other_order.id}
               |> Map.put(:stars, 2)
             ) ==
               {:error, :artist_removed}

      assert Reviews.update_buyer_review(review, %{stars: 1}) == {:error, :artist_removed}
      assert Reviews.soft_delete_buyer_review(review) == {:error, :artist_removed}
      assert Repo.get!(BuyerReview, review.id).stars == 5

      assert {:ok, removed} = Reviews.soft_delete_buyer_review(review, admin: true)
      assert removed.status == :removed
    end

    test "a report of a buyer is refused when it is sent", %{buyer: buyer, artist: artist} do
      {:ok, _} = ArtsyNeighbor.Artists.soft_delete_artist(artist)

      assert Reviews.create_flag(%{
               subject_type: "buyer",
               subject_id: buyer.id,
               reason: "Rude and threatening messages.",
               reporter_id: artist.user_id
             }) == {:error, :artist_removed}

      # Reporting something else, as any user, still works.
      assert {:ok, _flag} =
               Reviews.create_flag(%{
                 subject_type: "vendor",
                 subject_id: artist_fixture().id,
                 reason: "Sells copies of other people's work.",
                 reporter_id: artist.user_id
               })
    end

    test "can't report a buyer", %{buyer: buyer, artist: artist} do
      {:ok, removed} = ArtsyNeighbor.Artists.soft_delete_artist(artist)
      {:ok, resolved} = Reviews.resolve_subject("buyer", buyer.id)

      # The scope still holds the artist as loaded before the removal.
      refute Reviews.may_report?(%{user: nil, artist: artist}, resolved)
      refute Reviews.may_report?(%{user: nil, artist: removed}, resolved)
    end
  end
end
