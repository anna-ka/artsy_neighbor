defmodule ArtsyNeighbor.ReviewsFixtures do
  @moduledoc """
  Test helpers for creating entities via the `ArtsyNeighbor.Reviews` context.
  """

  alias ArtsyNeighbor.Repo
  alias ArtsyNeighbor.Reviews
  alias ArtsyNeighbor.Reviews.BuyerReview
  alias ArtsyNeighbor.Reviews.ProductReview
  alias ArtsyNeighbor.Reviews.VendorReview

  # The review fixtures put a review in the database directly, without
  # the rules of the Reviews context (who may write it, the order is
  # completed, the review window is open, the work is in the order), so
  # tests can set up any situation, e.g. a review of an order whose
  # window has long closed. The rules have their own tests, which call
  # the Reviews functions themselves. Give the ids of the order and of
  # the people/work, e.g.
  # `%{order_id: order.id, reviewer_id: buyer.id, artist_id: artist.id}`;
  # `stars` and `body` have defaults.

  def vendor_review_fixture(attrs \\ %{}) do
    attrs = Enum.into(attrs, %{stars: 5, body: "Great vendor!"})

    %VendorReview{
      order_id: attrs[:order_id],
      reviewer_id: attrs[:reviewer_id],
      artist_id: attrs[:artist_id],
      submitted_at: now()
    }
    |> VendorReview.changeset(attrs)
    |> Repo.insert!()
  end

  def buyer_review_fixture(attrs \\ %{}) do
    attrs = Enum.into(attrs, %{stars: 5, body: "Great buyer!"})

    %BuyerReview{
      order_id: attrs[:order_id],
      reviewer_id: attrs[:reviewer_id],
      buyer_id: attrs[:buyer_id],
      submitted_at: now()
    }
    |> BuyerReview.changeset(attrs)
    |> Repo.insert!()
  end

  def product_review_fixture(attrs \\ %{}) do
    attrs = Enum.into(attrs, %{stars: 5, body: "Great product!"})

    %ProductReview{
      order_id: attrs[:order_id],
      reviewer_id: attrs[:reviewer_id],
      product_id: attrs[:product_id],
      submitted_at: now()
    }
    |> ProductReview.changeset(attrs)
    |> Repo.insert!()
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  def flag_fixture(attrs \\ %{}) do
    {:ok, flag} =
      attrs
      |> Enum.into(%{
        subject_type: "vendor",
        reason: "This vendor never showed up for the scheduled pickup."
      })
      |> Reviews.create_flag()

    flag
  end

  @doc """
  Backdates submitted_at on a review, for testing edit-window expiry.
  """
  def backdate_submission(review, days_ago) do
    submitted_at =
      DateTime.utc_now()
      |> DateTime.add(-days_ago, :day)
      |> DateTime.truncate(:second)

    review
    |> Ecto.Changeset.change(submitted_at: submitted_at)
    |> Repo.update!()
  end
end
