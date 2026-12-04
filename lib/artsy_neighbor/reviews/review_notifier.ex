defmodule ArtsyNeighbor.Reviews.ReviewNotifier do
  import Swoosh.Email

  alias ArtsyNeighbor.Mailer

  # `kind` and `order_id` are only for the log if sending fails.
  defp deliver(recipient, kind, order_id, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from({"Artsy Neighbour", "contact@example.com"})
      |> subject(subject)
      |> text_body(body)

    # Never crashes; {:error, reason} when the mail wasn't sent.
    Mailer.send_email(email, kind, order_id: order_id)
  end

  @doc """
  Sent to the buyer when their order is marked complete.
  Includes a link to review the vendor.
  """
  def deliver_review_request_buyer(order_id, buyer_email, artist_name, review_url) do
    days = ArtsyNeighbor.Reviews.review_window_days()

    deliver(
      buyer_email,
      :review_request_buyer,
      order_id,
      "Your order from #{artist_name} is complete — leave a review",
      """

      ==============================

      Hi there,

      Your order from #{artist_name} is now complete. We hope you love your new piece!

      You have #{days} days to leave a review of your experience. Your review
      helps other buyers know what to expect and helps great artists get
      noticed.

      Leave your review here:
      #{review_url}

      Thank you for supporting local art!

      — Artsy Neighbour

      ==============================
      """
    )
  end

  @doc """
  Sent to the vendor when their order is marked complete.
  Includes a link to review the buyer.
  """
  def deliver_review_request_vendor(order_id, vendor_email, buyer_name, review_url) do
    days = ArtsyNeighbor.Reviews.review_window_days()

    deliver(
      vendor_email,
      :review_request_vendor,
      order_id,
      "Order complete — leave a review of your buyer",
      """

      ==============================

      Hi there,

      Your order with #{buyer_name} is now complete. Congratulations on the sale!

      You have #{days} days to leave a review of your buyer. Buyer reviews
      help the community stay safe and welcoming for everyone.

      Leave your review here:
      #{review_url}

      Thank you for being part of Artsy Neighbour!

      — Artsy Neighbour

      ==============================
      """
    )
  end
end
