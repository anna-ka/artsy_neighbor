defmodule ArtsyNeighbor.MailSenderTest do
  @moduledoc """
  Every email the site sends comes from `Mailer.sender/0`, the one
  address replies reach (`hello@localpalette.ca`, docs/mail.md), not
  from an address typed into each notifier.
  """
  use ArtsyNeighbor.DataCase, async: true

  import ArtsyNeighbor.AccountsFixtures

  alias ArtsyNeighbor.Mailer
  alias ArtsyNeighbor.Accounts.UserNotifier
  alias ArtsyNeighbor.Reviews.ReviewNotifier

  test "the sender is LocalPalette at hello@localpalette.ca" do
    assert Mailer.sender() == {"LocalPalette", "hello@localpalette.ca"}
  end

  test "account emails come from the sender" do
    user = user_fixture()

    {:ok, login_email} = UserNotifier.deliver_login_instructions(user, "https://example/link")
    assert login_email.from == Mailer.sender()

    {:ok, change_email} =
      UserNotifier.deliver_update_email_instructions(user, "https://example/link")

    assert change_email.from == Mailer.sender()
  end

  test "review requests come from the sender" do
    {:ok, buyer_email} =
      ReviewNotifier.deliver_review_request_buyer(
        1,
        "buyer@example.com",
        "An Artist",
        "https://example/review"
      )

    assert buyer_email.from == Mailer.sender()

    {:ok, vendor_email} =
      ReviewNotifier.deliver_review_request_vendor(
        1,
        "vendor@example.com",
        "A Buyer",
        "https://example/review"
      )

    assert vendor_email.from == Mailer.sender()
  end

  describe "the texts" do
    # Every email greets by username (never the email address), carries
    # its link, and ends with the signature that invites replies. The
    # Phoenix starter texts had "=====" lines and "Hi <email>".
    test "account emails greet by username and end with the signature" do
      # Not yet confirmed: the log-in link is the welcome email.
      user = unconfirmed_user_fixture(%{username: "sam_paints"})
      url = "https://example/link"

      {:ok, confirm_email} = UserNotifier.deliver_login_instructions(user, url)

      {:ok, login_email} =
        UserNotifier.deliver_login_instructions(%{user | confirmed_at: DateTime.utc_now()}, url)

      {:ok, change_email} = UserNotifier.deliver_update_email_instructions(user, url)

      for email <- [confirm_email, login_email, change_email] do
        assert email.text_body =~ "Hi sam_paints,"
        refute email.text_body =~ user.email
        assert email.text_body =~ url
        assert email.text_body =~ Mailer.signature()
        refute email.text_body =~ "====="
        assert email.subject =~ "LocalPalette"
      end

      assert confirm_email.subject =~ "Welcome"
      refute login_email.subject =~ "Welcome"
    end

    test "the log-in emails say how long the link works" do
      user = user_fixture()
      minutes = ArtsyNeighbor.Accounts.UserToken.magic_link_validity_in_minutes()
      days = ArtsyNeighbor.Accounts.UserToken.change_email_validity_in_days()

      {:ok, login_email} = UserNotifier.deliver_login_instructions(user, "https://example/link")
      assert login_email.text_body =~ "#{minutes} minutes"

      {:ok, change_email} =
        UserNotifier.deliver_update_email_instructions(user, "https://example/link")

      assert change_email.text_body =~ "#{days} days"
    end

    test "review requests carry the link and end with the signature" do
      {:ok, buyer_email} =
        ReviewNotifier.deliver_review_request_buyer(
          1,
          "buyer@example.com",
          "An Artist",
          "https://example/review-artist"
        )

      {:ok, vendor_email} =
        ReviewNotifier.deliver_review_request_vendor(
          1,
          "vendor@example.com",
          "a_buyer",
          "https://example/review-buyer"
        )

      assert buyer_email.subject =~ "An Artist"
      assert buyer_email.text_body =~ "https://example/review-artist"
      assert vendor_email.subject =~ "a_buyer"
      assert vendor_email.text_body =~ "https://example/review-buyer"

      for email <- [buyer_email, vendor_email] do
        assert email.text_body =~ Mailer.signature()
        refute email.text_body =~ "====="
      end
    end
  end
end
