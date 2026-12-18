defmodule ArtsyNeighbor.Reviews.ReviewNotifier do
  import Swoosh.Email

  alias ArtsyNeighbor.Mailer

  # `kind` and `order_id` are only for the log if sending fails.
  defp deliver(recipient, kind, order_id, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from(Mailer.sender())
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
      "Your order from #{artist_name} is complete: how did it go?",
      """
      Hello,

      Your order from #{artist_name} is complete. We hope you enjoy your
      new art!

      Would you tell others how it went? Your review helps other buyers
      know what to expect, and helps good artists get noticed. You can
      write it in the next #{days} days, here:

      #{review_url}

      Thank you for supporting local art.

      #{Mailer.signature()}
      """
    )
  end

  @doc """
  Sent to the vendor when their order is marked complete.
  Includes a link to review the buyer.
  """
  def deliver_review_request_vendor(order_id, vendor_email, buyer_name, review_url) do
    days = ArtsyNeighbor.Reviews.review_window_days()
    name = ArtsyNeighbor.platform_name()

    deliver(
      vendor_email,
      :review_request_vendor,
      order_id,
      "Your sale to #{buyer_name} is complete: how did it go?",
      """
      Hello,

      Your sale to #{buyer_name} is complete. Congratulations!

      Would you write a few words about the buyer? Reviews of buyers
      help keep #{name} safe and welcoming for everyone. You can
      write yours in the next #{days} days, here:

      #{review_url}

      Thank you for being part of #{name}.

      #{Mailer.signature()}
      """
    )
  end
end
