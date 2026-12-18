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
end
