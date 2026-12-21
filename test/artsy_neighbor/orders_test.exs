defmodule ArtsyNeighbor.OrdersTest do
  @moduledoc """
  Tests for the `ArtsyNeighbor.Orders` context — the order state machine and
  its supporting queries.

  ## The state machine

  An order moves through statuses roughly like this:

      :requested --confirm_order--> :confirmed --complete_pickup--> :completed
           |                             |
           +---------cancel_order--------+
                          |
                          v
                      :cancelled

  `:confirmed` has an optional sub-state driven by `pickup_scheduled_at`:
  once a vendor calls `schedule_pickup/3`, the order carries pickup
  date/time/address/instructions and a `complete_token` the buyer needs to
  complete the purchase. `cancel_pickup/2` clears that sub-state without
  changing `status` — the order is still `:confirmed`, just unscheduled again.

  ## Who may act (2026-11-23)

  Every function that changes an order takes the caller's scope first
  and works out from it whether they are the order's buyer, its vendor,
  or an admin; anyone else gets `{:error, :unauthorized}`. Most tests
  below act as the right person through `scope_for(order, role)`; the
  "who may act" tests at the end check the refusals.

  Every mutating function follows the same pattern: one clause with a status
  guard that does the real work, and a catch-all clause returning
  `{:error, :wrong_state}`. These tests exercise both sides of that guard for
  every function, across all four statuses (:requested, :confirmed — with and
  without a scheduled pickup —, :cancelled, :completed) wherever a given
  transition could plausibly be attempted from that status.

  ## The item-amendment rule (session of 2026-08-20)

  `add_item_to_order/3`, `remove_order_item/3` and `increment_order_item/3`
  all route through the private `do_amend/4` (so did `amend_order/2`,
  removed 2026-11-23 because nothing used it). Until this
  session, amending an order reset its status back to `:requested` and wiped
  `complete_token` — meaning a buyer standing at the vendor's door who wanted
  "just one more piece" would silently invalidate the pickup link the vendor
  had already sent, with no clear signal that anything had broken. `do_amend`
  now leaves `status`, `complete_token`, and all `pickup_*` fields untouched;
  only `subtotal`/`platform_fee`/`total` and the item rows themselves change.
  Several tests below exist specifically to pin this down as a regression
  guard — look for "stays confirmed" / "token preserved" in the test names.
  """

  use ArtsyNeighbor.DataCase

  alias ArtsyNeighbor.Orders
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Accounts.Admin
  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Conversations.ConversationEvent

  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.ProductsFixtures

  # ---------------------------------------------------------------------------
  # Test helpers
  #
  # Rather than inserting Order structs directly, these helpers drive orders
  # through the real Orders context functions (create_order, confirm_order,
  # schedule_pickup) — the same functions under test. This means a bug in
  # create_order can't hide behind a hand-built fixture; every test starts
  # from a genuinely-created order.
  # ---------------------------------------------------------------------------

  # Sets up a buyer, artist (with its own user), and a $50 product, then
  # creates a :requested order for one unit of it. Returns a map with
  # everything a test might need so call sites can pattern-match just the
  # keys they care about, e.g. `%{order: order, buyer: buyer} = new_order()`.
  defp new_order(attrs \\ %{}) do
    buyer = attrs[:buyer] || user_fixture()
    artist = attrs[:artist] || artist_fixture()

    product =
      attrs[:product] || product_fixture(artist_id: artist.id, price: attrs[:price] || "50.00")

    quantity = attrs[:quantity] || 1

    {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

    {:ok, order} =
      Orders.create_order(Scope.for_user(buyer), conversation, [
        %{product: product, quantity: quantity}
      ])

    %{order: order, buyer: buyer, artist: artist, product: product, conversation: conversation}
  end

  # The scope of someone acting on the order: its buyer (:buyer), the
  # user behind its artist profile (:vendor), or a new admin user
  # (:admin). Built with Scope.for_user/1, exactly as for a logged-in
  # visitor, so the tests go through the same role checks as the pages.
  defp scope_for(order, :buyer) do
    Scope.for_user(Repo.get!(User, order.buyer_id))
  end

  defp scope_for(order, :vendor) do
    artist = Repo.get!(Artist, order.artist_id)
    Scope.for_user(Repo.get!(User, artist.user_id))
  end

  defp scope_for(_order, :admin) do
    admin = user_fixture()
    Repo.insert!(%Admin{user_id: admin.id})
    Scope.for_user(admin)
  end

  # Advances a :requested order to :confirmed.
  defp confirm!(order) do
    {:ok, confirmed} = Orders.confirm_order(scope_for(order, :vendor), order)
    confirmed
  end

  # Schedules a pick-up on a :confirmed order and returns the *order*
  # (schedule_pickup itself returns {:ok, event}, not {:ok, order} — see the
  # dedicated test on that oddity below — so tests that need the resulting
  # order re-fetch it).
  defp schedule!(order, attrs \\ %{}) do
    details =
      Enum.into(attrs, %{
        date: "June 5, 2026",
        time: "2:00 PM",
        address: "123 Main St",
        instructions: "",
        completion_url: "http://localhost/complete"
      })

    {:ok, _event} = Orders.schedule_pickup(scope_for(order, :vendor), order, details)
    Orders.get_order!(order.id)
  end

  # A single order_item row for a given order, for asserting on quantity/price.
  defp sole_item(order) do
    order = Repo.preload(order, :items, force: true)
    [item] = order.items
    item
  end

  # ---------------------------------------------------------------------------
  # create_order/4
  # ---------------------------------------------------------------------------
  describe "create_order/4" do
    test "creates a :requested order with correct totals and item snapshot" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id, price: "50.00")
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert {:ok, order} =
               Orders.create_order(Scope.for_user(buyer), conversation, [
                 %{product: product, quantity: 2}
               ])

      assert order.status == :requested
      assert order.conversation_id == conversation.id
      assert order.buyer_id == buyer.id
      assert order.artist_id == artist.id
      # $50 x 2 = $100 subtotal, 5% platform fee = $5, total = $105.
      assert Decimal.equal?(order.subtotal, Decimal.new("100.00"))
      assert Decimal.equal?(order.platform_fee, Decimal.new("5.00"))
      assert Decimal.equal?(order.total, Decimal.new("105.00"))

      item = sole_item(order)
      assert item.quantity == 2
      assert item.product_id == product.id
      # unit_price and product_title are snapshotted onto the item so later
      # price/title edits on the Product don't retroactively change history.
      assert Decimal.equal?(item.unit_price, product.price)
      assert item.product_title == product.title
    end

    test "rounds the 5% platform fee half-up to the nearest cent" do
      # 33.33 * 0.05 = 1.6665 — the interesting case is whether this rounds
      # to 1.66 or 1.67. Confirmed against Decimal.round/2's default mode.
      %{order: order} = new_order(price: "33.33")

      assert Decimal.equal?(order.subtotal, Decimal.new("33.33"))
      assert Decimal.equal?(order.platform_fee, Decimal.new("1.67"))
      assert Decimal.equal?(order.total, Decimal.new("35.00"))
    end

    test "copies the artist's name onto the order" do
      buyer = user_fixture()
      artist = artist_fixture()
      %{order: order} = new_order(buyer: buyer, artist: artist)

      assert order.artist_name == artist.nickname
    end

    test "posts a status_change event describing the request" do
      %{order: order, conversation: conversation} = new_order(quantity: 3)

      [event] = Conversations.list_events_for_conversation(conversation.id)
      assert event.event_type == :status_change
      assert event.actor_type == :buyer
      assert event.to_status == "requested"
      assert event.order_id == order.id
      assert event.body =~ "×3"
    end

    test "stamps the conversation's last_event_at" do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      assert conversation.last_event_at == nil

      %{conversation: same_conversation} = new_order(buyer: buyer, artist: artist)
      reloaded = Conversations.get_conversation_all_status!(same_conversation.id)
      refute is_nil(reloaded.last_event_at)
    end

    test "rejects a non-positive-integer quantity before touching the database" do
      # Totals are computed with Decimal math before any changeset runs, so
      # this guard exists specifically to turn a bad quantity into a clean
      # error instead of a Decimal.new/1 crash (nil, 0, negative, or a float
      # would all otherwise blow up calculate_totals_from_specs/1).
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      for bad_quantity <- [nil, 0, -1] do
        assert Orders.create_order(Scope.for_user(buyer), conversation, [
                 %{product: product, quantity: 1},
                 %{product: product, quantity: bad_quantity}
               ]) == {:error, :invalid_quantity}
      end

      assert Orders.list_orders_for_buyer(buyer.id) == []
    end
  end

  # ---------------------------------------------------------------------------
  # confirm_order/2 — :requested -> :confirmed
  # ---------------------------------------------------------------------------
  describe "confirm_order/2" do
    test "moves a :requested order to :confirmed and issues a completion token" do
      %{order: order} = new_order()
      assert order.complete_token == nil

      assert {:ok, confirmed} = Orders.confirm_order(scope_for(order, :vendor), order)
      assert confirmed.status == :confirmed
      refute is_nil(confirmed.complete_token)
      refute is_nil(confirmed.complete_token_at)
    end

    test "posts a status_change event from the vendor" do
      %{order: order, conversation: conversation} = new_order()
      confirm!(order)

      events = Conversations.list_events_for_conversation(conversation.id)
      assert Enum.any?(events, &(&1.actor_type == :vendor and &1.to_status == "confirmed"))
    end

    test "refuses to confirm an already-:confirmed order" do
      %{order: order} = new_order()
      confirmed = confirm!(order)

      assert Orders.confirm_order(scope_for(confirmed, :vendor), confirmed) ==
               {:error, :wrong_state}
    end

    test "refuses to confirm a :cancelled order" do
      %{order: order} = new_order()
      {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)

      assert Orders.confirm_order(scope_for(cancelled, :vendor), cancelled) ==
               {:error, :wrong_state}
    end

    test "refuses to confirm a :completed order" do
      %{order: order} = new_order()
      confirmed = confirm!(order)
      completed = complete!(confirmed)

      assert Orders.confirm_order(scope_for(completed, :vendor), completed) ==
               {:error, :wrong_state}
    end
  end

  # ---------------------------------------------------------------------------
  # complete_pickup/3 — :confirmed -> :completed
  # ---------------------------------------------------------------------------
  describe "complete_pickup/3" do
    test "completes a :confirmed pickup order given the correct token" do
      %{order: order} = new_order()
      confirmed = confirm!(order) |> then(&Orders.get_order!(&1.id))

      assert {:ok, completed} =
               Orders.complete_pickup(
                 scope_for(confirmed, :buyer),
                 confirmed,
                 confirmed.complete_token
               )

      assert completed.status == :completed
      refute is_nil(completed.completed_at)
    end

    test "uses constant-time comparison — a wrong token is rejected" do
      %{order: order} = new_order()
      confirmed = confirm!(order) |> then(&Orders.get_order!(&1.id))

      assert Orders.complete_pickup(
               scope_for(confirmed, :buyer),
               confirmed,
               "not-the-right-token"
             ) == {:error, :invalid_token}
    end

    test "an order that was never confirmed (no token yet) is rejected regardless of status" do
      %{order: order} = new_order()
      order = Orders.get_order!(order.id)

      assert Orders.complete_pickup(scope_for(order, :buyer), order, "anything") ==
               {:error, :invalid_token}
    end

    test "a token that belonged to a now-:cancelled order no longer works" do
      # cancel_order does not clear complete_token, so this specifically
      # exercises the status guard rather than the token-nil guard above.
      %{order: order} = new_order()
      confirmed = confirm!(order) |> then(&Orders.get_order!(&1.id))
      {:ok, cancelled} = Orders.cancel_order(scope_for(confirmed, :buyer), confirmed)

      assert Orders.complete_pickup(
               scope_for(cancelled, :buyer),
               cancelled,
               confirmed.complete_token
             ) == {:error, :wrong_state}
    end

    test "a :delivery order can never be completed (no delivery flow exists yet)" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      {:ok, order} =
        Orders.create_order(
          Scope.for_user(buyer),
          conversation,
          [%{product: product, quantity: 1}],
          :delivery
        )

      confirmed = confirm!(order) |> then(&Orders.get_order!(&1.id))

      assert Orders.complete_pickup(
               scope_for(confirmed, :buyer),
               confirmed,
               confirmed.complete_token
             ) == {:error, :wrong_state}
    end
  end

  # Small local helper (defined after the describe blocks that use it is
  # fine in Elixir — private functions are resolved at compile time).
  defp complete!(order) do
    order = Orders.get_order!(order.id)

    {:ok, completed} =
      Orders.complete_pickup(scope_for(order, :buyer), order, order.complete_token)

    completed
  end

  # ---------------------------------------------------------------------------
  # add_item_to_order/3
  # ---------------------------------------------------------------------------
  describe "add_item_to_order/3" do
    test "adds a new product as a new line item with quantity 1" do
      %{order: order, artist: artist} = new_order()
      other_product = product_fixture(artist_id: artist.id, price: "20.00")

      assert {:ok, updated} =
               Orders.add_item_to_order(scope_for(order, :buyer), order, other_product)

      # force: true — do_amend deletes/reinserts item rows out from under the
      # returned struct's association, so a plain preload here would silently
      # return the pre-amendment items rather than re-querying. See the note
      # on the same force: true in Orders.add_item_to_order/3 itself.
      items = Repo.preload(updated, :items, force: true).items
      assert length(items) == 2
      assert Enum.find(items, &(&1.product_id == other_product.id)).quantity == 1
      # $50 + $20 = $70 subtotal, 5% = $3.50, total $73.50.
      assert Decimal.equal?(updated.total, Decimal.new("73.50"))
    end

    test "adding a product already on the order increments its quantity instead of duplicating" do
      %{order: order, product: product} = new_order()

      {:ok, updated} = Orders.add_item_to_order(scope_for(order, :buyer), order, product)
      items = Repo.preload(updated, :items, force: true).items
      assert length(items) == 1
      assert hd(items).quantity == 2
    end

    test "labels the event by actor_type — buyer vs vendor" do
      %{order: order, artist: artist, conversation: conversation} = new_order()
      other_product = product_fixture(artist_id: artist.id)

      {:ok, order} = Orders.add_item_to_order(scope_for(order, :vendor), order, other_product)
      [_original, event] = Conversations.list_events_for_conversation(conversation.id)
      assert event.body =~ "Vendor added"

      {:ok, _} = Orders.add_item_to_order(scope_for(order, :buyer), order, other_product)
      [_, _, event2] = Conversations.list_events_for_conversation(conversation.id)
      assert event2.body =~ "Buyer added"
    end

    # --- Regression coverage: amending a :confirmed order keeps it :confirmed ---
    test "adding an item to a :confirmed order leaves it :confirmed and keeps the same completion token" do
      %{order: order, artist: artist} = new_order()
      confirmed = confirm!(order)
      other_product = product_fixture(artist_id: artist.id)

      {:ok, updated} =
        Orders.add_item_to_order(scope_for(confirmed, :buyer), confirmed, other_product)

      assert updated.status == :confirmed
      assert updated.complete_token == confirmed.complete_token
    end

    test "adding an item to a :confirmed order with a scheduled pickup preserves the pickup details" do
      %{order: order, artist: artist} = new_order()
      confirmed = confirm!(order)
      scheduled = schedule!(confirmed)
      other_product = product_fixture(artist_id: artist.id)

      {:ok, updated} =
        Orders.add_item_to_order(scope_for(scheduled, :buyer), scheduled, other_product)

      assert updated.status == :confirmed
      assert updated.complete_token == scheduled.complete_token
      assert updated.pickup_date == scheduled.pickup_date
      assert updated.pickup_time == scheduled.pickup_time
      assert updated.pickup_address == scheduled.pickup_address
      assert updated.pickup_scheduled_at == scheduled.pickup_scheduled_at
    end

    test "cannot add an item to a :cancelled order" do
      %{order: order, artist: artist} = new_order()
      {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)
      other_product = product_fixture(artist_id: artist.id)

      assert Orders.add_item_to_order(scope_for(cancelled, :buyer), cancelled, other_product) ==
               {:error, :wrong_state}
    end

    test "cannot add an item to a :completed order" do
      %{order: order, artist: artist} = new_order()
      completed = confirm!(order) |> complete!()
      other_product = product_fixture(artist_id: artist.id)

      assert Orders.add_item_to_order(scope_for(completed, :buyer), completed, other_product) ==
               {:error, :wrong_state}
    end
  end

  # ---------------------------------------------------------------------------
  # remove_order_item/3
  #
  # Covers both directions the prompt asked for explicitly: decrementing a
  # multi-quantity line down (but staying above zero), and the "below zero"
  # boundary — removing the last unit of a line, and removing the very last
  # item on an order, which cancels the whole order rather than leaving it
  # open with nothing in it.
  # ---------------------------------------------------------------------------
  describe "remove_order_item/3" do
    test "decrementing a line above quantity 1 just reduces the quantity" do
      %{order: order} = new_order(quantity: 3)
      item = sole_item(order)

      assert {:ok, updated} = Orders.remove_order_item(scope_for(order, :buyer), order, item.id)
      assert updated.status == :requested
      assert sole_item(updated).quantity == 2
    end

    test "decrementing a line at quantity 1, with other items remaining, removes just that line" do
      %{order: order, artist: artist, buyer: buyer} = new_order(quantity: 1)
      second_product = product_fixture(artist_id: artist.id)
      {:ok, order} = Orders.add_item_to_order(scope_for(order, :buyer), order, second_product)

      first_item =
        Enum.find(
          Repo.preload(order, :items, force: true).items,
          &(&1.product_id != second_product.id)
        )

      assert {:ok, updated} =
               Orders.remove_order_item(scope_for(order, :buyer), order, first_item.id)

      remaining = Repo.preload(updated, :items, force: true).items
      assert length(remaining) == 1
      assert hd(remaining).product_id == second_product.id
      assert updated.status == :requested
      assert updated.buyer_id == buyer.id
    end

    test "removing the only remaining item cancels the whole order (the below-zero boundary)" do
      %{order: order} = new_order(quantity: 1)
      item = sole_item(order)

      assert {:ok, cancelled} = Orders.remove_order_item(scope_for(order, :buyer), order, item.id)
      assert cancelled.status == :cancelled
    end

    test "removing the last unit of the last line item on a :confirmed order also cancels it" do
      %{order: order} = new_order(quantity: 1)
      confirmed = confirm!(order)
      item = sole_item(confirmed)

      assert {:ok, cancelled} =
               Orders.remove_order_item(scope_for(confirmed, :vendor), confirmed, item.id)

      assert cancelled.status == :cancelled
    end

    test "a cancelled order cannot be decremented further — no going below the cancelled floor" do
      %{order: order} = new_order(quantity: 1)
      item = sole_item(order)
      {:ok, cancelled} = Orders.remove_order_item(scope_for(order, :buyer), order, item.id)

      # There is no item left to reference, but even attempting the call
      # (e.g. with a stale item id from the client) hits the status guard
      # first and is refused.
      assert Orders.remove_order_item(scope_for(cancelled, :buyer), cancelled, item.id) ==
               {:error, :wrong_state}
    end

    # An admin's change is recorded as coming from the platform, under
    # its name (config :platform_name), with actor_type :system.
    test "labels the event by who acted — buyer, vendor, or the platform for an admin" do
      platform = ArtsyNeighbor.platform_name()

      for {role, expected_label, expected_actor_type} <- [
            {:buyer, "Buyer", :buyer},
            {:vendor, "Vendor", :vendor},
            {:admin, platform, :system}
          ] do
        %{order: order, conversation: conversation} = new_order(quantity: 2)
        item = sole_item(order)

        {:ok, _} = Orders.remove_order_item(scope_for(order, role), order, item.id)
        [_original, event] = Conversations.list_events_for_conversation(conversation.id)
        assert event.body =~ expected_label
        assert event.actor_type == expected_actor_type
      end
    end

    test "returns :not_found for an item id that doesn't belong to the order" do
      %{order: order} = new_order()
      assert Orders.remove_order_item(scope_for(order, :buyer), order, -1) == {:error, :not_found}
    end

    test "refuses to touch a :completed order" do
      %{order: order} = new_order(quantity: 2)
      completed = confirm!(order) |> complete!()
      item = sole_item(completed)

      assert Orders.remove_order_item(scope_for(completed, :buyer), completed, item.id) ==
               {:error, :wrong_state}
    end

    # --- Regression coverage: amending a :confirmed order keeps it :confirmed ---
    test "decrementing (without emptying) a :confirmed order with a scheduled pickup stays :confirmed" do
      %{order: order} = new_order(quantity: 2)
      confirmed = confirm!(order)
      scheduled = schedule!(confirmed)
      item = sole_item(scheduled)

      {:ok, updated} = Orders.remove_order_item(scope_for(scheduled, :buyer), scheduled, item.id)
      assert updated.status == :confirmed
      assert updated.complete_token == scheduled.complete_token
      assert updated.pickup_scheduled_at == scheduled.pickup_scheduled_at
    end
  end

  # ---------------------------------------------------------------------------
  # increment_order_item/3
  # ---------------------------------------------------------------------------
  describe "increment_order_item/3" do
    test "increments the quantity by 1" do
      %{order: order} = new_order(quantity: 1)
      item = sole_item(order)

      assert {:ok, updated} =
               Orders.increment_order_item(scope_for(order, :buyer), order, item.id)

      assert sole_item(updated).quantity == 2
    end

    test "keeps the original snapshot unit_price even if the product's price has since changed" do
      %{order: order, product: product} = new_order(price: "50.00")
      item = sole_item(order)

      {:ok, _same_product} =
        Products.update_product(admin_scope_fixture(), product, %{price: "999.00"})

      {:ok, updated} = Orders.increment_order_item(scope_for(order, :buyer), order, item.id)
      new_item = sole_item(updated)
      assert new_item.quantity == 2
      assert Decimal.equal?(new_item.unit_price, Decimal.new("50.00"))
      # Total reflects 2 x the *snapshotted* price, not the new product price.
      assert Decimal.equal?(updated.total, Decimal.new("105.00"))
    end

    test "labels the event by actor_type — buyer vs vendor" do
      %{order: order, conversation: conversation} = new_order()
      item = sole_item(order)

      {:ok, order} = Orders.increment_order_item(scope_for(order, :vendor), order, item.id)
      [_original, event] = Conversations.list_events_for_conversation(conversation.id)
      assert event.body =~ "Vendor incremented"

      item2 = sole_item(order)
      {:ok, _} = Orders.increment_order_item(scope_for(order, :buyer), order, item2.id)
      [_, _, event2] = Conversations.list_events_for_conversation(conversation.id)
      assert event2.body =~ "Buyer incremented"
    end

    test "returns :not_found for an item id that doesn't belong to the order" do
      %{order: order} = new_order()

      assert Orders.increment_order_item(scope_for(order, :buyer), order, -1) ==
               {:error, :not_found}
    end

    test "refuses to touch a :cancelled order" do
      %{order: order} = new_order()
      item = sole_item(order)
      {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)

      assert Orders.increment_order_item(scope_for(cancelled, :buyer), cancelled, item.id) ==
               {:error, :wrong_state}
    end

    # --- Regression coverage: amending a :confirmed order keeps it :confirmed ---
    test "incrementing on a :confirmed order with a scheduled pickup stays :confirmed with the same token" do
      %{order: order} = new_order()
      confirmed = confirm!(order)
      scheduled = schedule!(confirmed)
      item = sole_item(scheduled)

      {:ok, updated} =
        Orders.increment_order_item(scope_for(scheduled, :vendor), scheduled, item.id)

      assert updated.status == :confirmed
      assert updated.complete_token == scheduled.complete_token
      assert updated.pickup_address == scheduled.pickup_address
    end
  end

  # ---------------------------------------------------------------------------
  # cancel_order/2
  #
  # Only :requested/:confirmed orders can be cancelled. Includes a
  # regression test: a :completed order used to be cancellable after the
  # fact (after review-request messages had already gone out).
  # ---------------------------------------------------------------------------
  describe "cancel_order/2" do
    test "cancels a :requested order" do
      %{order: order} = new_order()
      assert {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)
      assert cancelled.status == :cancelled
    end

    test "cancels a :confirmed order" do
      %{order: order} = new_order()
      confirmed = confirm!(order)
      assert {:ok, cancelled} = Orders.cancel_order(scope_for(confirmed, :vendor), confirmed)
      assert cancelled.status == :cancelled
    end

    test "cancels a :confirmed order that has a scheduled pickup" do
      %{order: order} = new_order()
      confirmed = confirm!(order)
      scheduled = schedule!(confirmed)
      assert {:ok, cancelled} = Orders.cancel_order(scope_for(scheduled, :buyer), scheduled)
      assert cancelled.status == :cancelled
    end

    # --- Regression coverage: cancel_order/2's status guard ---
    test "refuses to cancel a :completed order" do
      %{order: order} = new_order()
      completed = confirm!(order) |> complete!()

      assert Orders.cancel_order(scope_for(completed, :buyer), completed) ==
               {:error, :wrong_state}
    end

    test "refuses to cancel an already-:cancelled order" do
      %{order: order} = new_order()
      {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)

      assert Orders.cancel_order(scope_for(cancelled, :buyer), cancelled) ==
               {:error, :wrong_state}
    end

    test "records who cancelled and an item summary in the event body" do
      %{order: order, conversation: conversation} = new_order(quantity: 5)
      {:ok, _} = Orders.cancel_order(scope_for(order, :vendor), order)

      [_original, event] = Conversations.list_events_for_conversation(conversation.id)
      assert event.actor_type == :vendor
      assert event.to_status == "cancelled"
      assert event.body =~ "Vendor cancelled"
      assert event.body =~ "×5"
    end

    test "summarizes multiple distinct items as \"N items\" rather than listing titles" do
      %{order: order, artist: artist, conversation: conversation} = new_order(quantity: 1)
      p2 = product_fixture(artist_id: artist.id)
      {:ok, order} = Orders.add_item_to_order(scope_for(order, :buyer), order, p2)
      {:ok, _} = Orders.cancel_order(scope_for(order, :buyer), order)

      events = Conversations.list_events_for_conversation(conversation.id)
      cancel_event = Enum.find(events, &(&1.to_status == "cancelled"))
      assert cancel_event.body =~ "2 items"
    end
  end

  # ---------------------------------------------------------------------------
  # schedule_pickup/3 — sub-state of :confirmed
  # ---------------------------------------------------------------------------
  describe "schedule_pickup/3" do
    test "stores the pickup details and stamps pickup_scheduled_at" do
      %{order: order} = new_order()
      confirmed = confirm!(order)

      assert {:ok, event} =
               Orders.schedule_pickup(scope_for(confirmed, :vendor), confirmed, %{
                 date: "June 5, 2026",
                 time: "2:00 PM",
                 address: "123 Main St",
                 instructions: "Ring the bell",
                 completion_url: "http://localhost/complete"
               })

      # Notably returns {:ok, event}, not {:ok, order} — unlike every other
      # mutator in this module. Callers that need the order re-fetch it
      # (see the `schedule!/2` test helper above). Documented here so this
      # inconsistency reads as "known", not "surprising", if it's ever hit.
      assert %ArtsyNeighbor.Conversations.ConversationEvent{} = event
      assert event.body =~ "Pick-up scheduled!"
      assert event.body =~ "Ring the bell"

      updated = Orders.get_order!(confirmed.id)
      assert updated.pickup_date == "June 5, 2026"
      assert updated.pickup_time == "2:00 PM"
      assert updated.pickup_address == "123 Main St"
      assert updated.pickup_instructions == "Ring the bell"
      refute is_nil(updated.pickup_scheduled_at)
    end

    test "date and time are optional — a blank date/time still shares the address and link" do
      %{order: order} = new_order()
      confirmed = confirm!(order)

      {:ok, event} =
        Orders.schedule_pickup(scope_for(confirmed, :vendor), confirmed, %{
          date: "",
          time: "",
          address: "123 Main St",
          instructions: "",
          completion_url: "http://localhost/complete"
        })

      # Different heading when there's no date/time to report, so the
      # message doesn't misleadingly claim something was "scheduled".
      assert event.body =~ "Pick-up info shared"
      refute event.body =~ "Pick-up scheduled!"
      refute event.body =~ "Date:"
      refute event.body =~ "Time:"
      assert event.body =~ "Address: 123 Main St"

      updated = Orders.get_order!(confirmed.id)
      assert updated.pickup_date == nil
      assert updated.pickup_time == nil
      # Still fully usable — the order is scheduled/confirmed, just without
      # a stated date/time (e.g. it was agreed informally in chat).
      refute is_nil(updated.pickup_scheduled_at)
    end

    test "blank instructions are stored as nil, not an empty string" do
      %{order: order} = new_order()
      confirmed = confirm!(order)
      updated = schedule!(confirmed, instructions: "")

      assert updated.pickup_instructions == nil
    end

    test "refuses to schedule a pickup for a :requested (not yet confirmed) order" do
      %{order: order} = new_order()

      assert Orders.schedule_pickup(scope_for(order, :vendor), order, %{
               date: "",
               time: "",
               address: "x",
               instructions: "",
               completion_url: "x"
             }) ==
               {:error, :wrong_state}
    end

    test "refuses to schedule a pickup for a :cancelled order" do
      %{order: order} = new_order()
      {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)

      assert Orders.schedule_pickup(scope_for(cancelled, :vendor), cancelled, %{
               date: "",
               time: "",
               address: "x",
               instructions: "",
               completion_url: "x"
             }) ==
               {:error, :wrong_state}
    end
  end

  # ---------------------------------------------------------------------------
  # cancel_pickup/2 — clears the scheduled sub-state, status stays :confirmed
  # ---------------------------------------------------------------------------
  describe "cancel_pickup/2" do
    test "clears all pickup fields but leaves status :confirmed" do
      %{order: order} = new_order()
      confirmed = confirm!(order)
      scheduled = schedule!(confirmed)

      assert {:ok, updated} = Orders.cancel_pickup(scope_for(scheduled, :buyer), scheduled)
      assert updated.status == :confirmed
      assert updated.pickup_date == nil
      assert updated.pickup_time == nil
      assert updated.pickup_address == nil
      assert updated.pickup_instructions == nil
      assert updated.pickup_scheduled_at == nil
      # The completion token itself is untouched — cancelling the pickup
      # slot doesn't undo the vendor's original confirmation.
      assert updated.complete_token == scheduled.complete_token
    end

    test "the message differs depending on who cancelled" do
      %{order: order, conversation: conversation} = new_order()
      confirmed = confirm!(order)
      scheduled = schedule!(confirmed)
      {:ok, _} = Orders.cancel_pickup(scope_for(scheduled, :buyer), scheduled)

      events = Conversations.list_events_for_conversation(conversation.id)
      cancel_event = List.last(events)
      assert cancel_event.body =~ "Buyer requested a new pick-up time"
    end

    test "refuses when there is no pickup currently scheduled" do
      %{order: order} = new_order()
      confirmed = confirm!(order)

      assert Orders.cancel_pickup(scope_for(confirmed, :buyer), confirmed) ==
               {:error, :wrong_state}
    end

    test "refuses on a :requested order (can't have a scheduled pickup at all)" do
      %{order: order} = new_order()
      assert Orders.cancel_pickup(scope_for(order, :buyer), order) == {:error, :wrong_state}
    end
  end

  # ---------------------------------------------------------------------------
  # Read/query functions
  # ---------------------------------------------------------------------------
  describe "has_open_order_for_product?/2" do
    test "true when an open order contains the product" do
      %{order: order, product: product, conversation: conversation} = new_order()
      assert Orders.has_open_order_for_product?(conversation.id, product.id)
      assert order.status == :requested
    end

    test "false once the order is cancelled" do
      %{order: order, product: product, conversation: conversation} = new_order()
      {:ok, _} = Orders.cancel_order(scope_for(order, :buyer), order)

      refute Orders.has_open_order_for_product?(conversation.id, product.id)
    end

    test "false for a product that isn't on any open order in that conversation" do
      %{conversation: conversation, artist: artist} = new_order()
      other_product = product_fixture(artist_id: artist.id)

      refute Orders.has_open_order_for_product?(conversation.id, other_product.id)
    end
  end

  describe "get_open_order_for_conversation/1" do
    # Regression guard: this function used to not preload :items, which
    # crashed ProductLive.Show whenever it checked `order.items` on the
    # result (Ecto.Association.NotLoaded is not Enumerable). Fixed to match
    # list_open_orders_for_conversation/1, which always preloaded items.
    test "preloads :items so callers can safely inspect them" do
      %{order: order, conversation: conversation} = new_order()
      found = Orders.get_open_order_for_conversation(conversation.id)

      assert found.id == order.id
      assert %Ecto.Association.NotLoaded{} != found.items
      assert Enum.count(found.items) == 1
    end

    test "returns nil when there is no open order" do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert Orders.get_open_order_for_conversation(conversation.id) == nil
    end

    test "returns nil once the only order has been cancelled" do
      %{order: order, conversation: conversation} = new_order()
      {:ok, _} = Orders.cancel_order(scope_for(order, :buyer), order)

      assert Orders.get_open_order_for_conversation(conversation.id) == nil
    end

    test "returns the most recently inserted open order when there are several" do
      buyer = user_fixture()
      artist = artist_fixture()
      p1 = product_fixture(artist_id: artist.id)
      p2 = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      {:ok, _first} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p1, quantity: 1}])

      {:ok, second} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p2, quantity: 1}])

      assert Orders.get_open_order_for_conversation(conversation.id).id == second.id
    end
  end

  describe "list_open_orders_for_conversation/1" do
    test "only returns :requested and :confirmed orders, newest first" do
      buyer = user_fixture()
      artist = artist_fixture()
      p1 = product_fixture(artist_id: artist.id)
      p2 = product_fixture(artist_id: artist.id)
      p3 = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      {:ok, requested} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p1, quantity: 1}])

      {:ok, to_confirm} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p2, quantity: 1}])

      confirmed = confirm!(to_confirm)

      {:ok, to_cancel} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p3, quantity: 1}])

      {:ok, _cancelled} = Orders.cancel_order(scope_for(to_cancel, :buyer), to_cancel)

      open = Orders.list_open_orders_for_conversation(conversation.id)
      assert Enum.map(open, & &1.id) == [confirmed.id, requested.id]
    end
  end

  describe "get_order!/1" do
    test "preloads buyer, artist, and items with product/product_images" do
      %{order: order, buyer: buyer, artist: artist} = new_order()
      found = Orders.get_order!(order.id)

      assert found.buyer.id == buyer.id
      assert found.artist.id == artist.id
      [item] = found.items
      refute match?(%Ecto.Association.NotLoaded{}, item.product)
    end

    test "raises for a nonexistent id" do
      assert_raise Ecto.NoResultsError, fn -> Orders.get_order!(-1) end
    end
  end

  describe "list_orders_for_buyer/1 and list_orders_for_artist/1" do
    test "list_orders_for_buyer/1 returns only that buyer's orders, newest first" do
      buyer = user_fixture()
      other_buyer = user_fixture()
      artist = artist_fixture()
      p = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      {:ok, other_conversation} =
        Conversations.find_or_create_conversation(other_buyer.id, artist.id)

      {:ok, first} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p, quantity: 1}])

      {:ok, second} =
        Orders.create_order(Scope.for_user(buyer), conversation, [%{product: p, quantity: 1}])

      {:ok, _other} =
        Orders.create_order(Scope.for_user(other_buyer), other_conversation, [
          %{product: p, quantity: 1}
        ])

      result = Orders.list_orders_for_buyer(buyer.id)
      assert Enum.map(result, & &1.id) == [second.id, first.id]
    end

    test "list_orders_for_artist/1 returns only that artist's orders, regardless of status" do
      %{order: order, artist: artist} = new_order()
      {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)
      other_artist = artist_fixture()
      %{} = new_order(artist: other_artist)

      result = Orders.list_orders_for_artist(artist.id)
      assert Enum.map(result, & &1.id) == [cancelled.id]
    end

    test "list_recent_orders_for_artist/2 returns only the newest few, newest first" do
      artist = artist_fixture()

      ids =
        for _ <- 1..4 do
          %{order: order} = new_order(artist: artist)
          order.id
        end

      %{} = new_order()

      result = Orders.list_recent_orders_for_artist(artist.id, 3)
      assert Enum.map(result, fn order -> order.id end) == ids |> Enum.reverse() |> Enum.take(3)
      # The buyer is loaded too: the dashboard shows their username.
      assert Enum.all?(result, fn order -> order.buyer.username end)
    end
  end

  # ---------------------------------------------------------------------------
  # Who may act (2026-11-23)
  #
  # The Orders functions work out the caller's role from their scope and
  # refuse anyone the function doesn't allow. These tests call them as
  # the wrong person and check both the {:error, :unauthorized} and that
  # nothing changed. (The tests above all act as the right person.)
  # ---------------------------------------------------------------------------

  # A confirmed order with a pick-up scheduled, so that every function
  # (including cancel_pickup and complete_pickup) would otherwise succeed
  # on it.
  defp scheduled_order do
    %{order: order} = setup = new_order(quantity: 2)
    scheduled = order |> confirm!() |> schedule!()
    Map.put(setup, :order, scheduled)
  end

  # Calls every order-changing function on the order as this scope and
  # returns the results by function name.
  defp try_everything(scope, order, product) do
    item = sole_item(order)

    %{
      confirm_order: Orders.confirm_order(scope, order),
      schedule_pickup:
        Orders.schedule_pickup(scope, order, %{
          date: "",
          time: "",
          address: "Elsewhere",
          instructions: "",
          completion_url: "http://localhost/complete"
        }),
      cancel_pickup: Orders.cancel_pickup(scope, order),
      complete_pickup: Orders.complete_pickup(scope, order, order.complete_token),
      add_item_to_order: Orders.add_item_to_order(scope, order, product),
      increment_order_item: Orders.increment_order_item(scope, order, item.id),
      remove_order_item: Orders.remove_order_item(scope, order, item.id),
      cancel_order: Orders.cancel_order(scope, order)
    }
  end

  # The parts of an order that any of those functions would change.
  defp order_state(order) do
    order = Orders.get_order!(order.id)

    %{
      status: order.status,
      pickup_address: order.pickup_address,
      items: Enum.map(order.items, fn item -> {item.product_id, item.quantity} end)
    }
  end

  # Every order event marks the conversation unread for the other side
  # (so they see the dot after a reload, not only while on the site),
  # never for the person who made the change (audit C-11). Times are set
  # hours back so that "now", to the second, is clearly later.
  describe "order events and unread" do
    # Both sides had read everything, two hours ago.
    defp all_read_two_hours_ago(conversation) do
      two_hours_ago = DateTime.utc_now() |> DateTime.add(-7200)

      Repo.update_all(
        from(c in Conversations.Conversation, where: c.id == ^conversation.id),
        set: [
          last_event_at: two_hours_ago,
          buyer_last_read_at: two_hours_ago,
          vendor_last_read_at: two_hours_ago
        ]
      )
    end

    defp unread_for_buyer?(order) do
      order.conversation_id in Conversations.list_unread_conversation_ids_for_buyer(
        order.buyer_id
      )
    end

    defp unread_for_vendor?(order) do
      order.conversation_id in Conversations.list_unread_conversation_ids_for_artist(
        order.artist_id
      )
    end

    test "the buyer's purchase request is unread for the vendor, not for the buyer" do
      %{order: order} = new_order()

      refute unread_for_buyer?(order)
      assert unread_for_vendor?(order)
    end

    test "the vendor's confirmation is unread for the buyer, not for the vendor" do
      %{order: order, conversation: conversation} = new_order()
      all_read_two_hours_ago(conversation)

      confirm!(order)

      assert unread_for_buyer?(order)
      refute unread_for_vendor?(order)
    end

    test "the buyer's cancellation is unread for the vendor, not for the buyer" do
      %{order: order, conversation: conversation} = new_order()
      all_read_two_hours_ago(conversation)

      {:ok, _cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)

      refute unread_for_buyer?(order)
      assert unread_for_vendor?(order)
    end

    # The times are kept to the microsecond: in whole seconds, a message
    # in the same second as the vendor's own action counted as read for
    # the vendor (code review of the C-11 fix).
    test "a buyer's message straight after the vendor's confirmation is unread for the vendor" do
      %{order: order, conversation: conversation} = new_order()
      all_read_two_hours_ago(conversation)

      confirm!(order)

      conversation = Repo.preload(conversation, :artist)

      {:ok, _} =
        Conversations.create_message_event(conversation, order.buyer_id, :buyer, "Thanks!")

      assert unread_for_vendor?(order)
    end

    # A vendor can confirm from the Sales page without opening the
    # conversation: a buyer's message waiting there must stay unread.
    test "a message the vendor hasn't seen stays unread when they confirm" do
      %{order: order, conversation: conversation} = new_order()
      all_read_two_hours_ago(conversation)

      one_hour_ago = DateTime.utc_now() |> DateTime.add(-3600)

      Repo.update_all(
        from(c in Conversations.Conversation, where: c.id == ^conversation.id),
        set: [last_event_at: one_hour_ago, buyer_last_read_at: one_hour_ago]
      )

      confirm!(order)

      assert unread_for_vendor?(order)
    end
  end

  # Audit C-4: values the database can't hold used to crash the save.
  describe "limits" do
    test "an order can hold at most 99 of one work" do
      assert %{order: order, product: product} = new_order(quantity: 99)
      item = sole_item(order)

      assert Orders.increment_order_item(scope_for(order, :buyer), order, item.id) ==
               {:error, :quantity_limit}

      assert Orders.add_item_to_order(scope_for(order, :vendor), order, product) ==
               {:error, :quantity_limit}

      assert sole_item(order).quantity == 99
    end

    test "an item saved with more than 99 before the limit can still go down" do
      %{order: order} = new_order(quantity: 1)
      item = sole_item(order)
      # As if saved before 2026-11-27, when there was no limit.
      Repo.update_all(
        from(i in ArtsyNeighbor.Orders.OrderItem, where: i.id == ^item.id),
        set: [quantity: 150]
      )

      assert {:ok, updated} =
               Orders.remove_order_item(scope_for(order, :buyer), order, item.id)

      assert sole_item(updated).quantity == 149

      assert Orders.increment_order_item(scope_for(order, :buyer), updated, sole_item(updated).id) ==
               {:error, :quantity_limit}
    end

    test "an order can't start with more than 99 of one work" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert Orders.create_order(Scope.for_user(buyer), conversation, [
               %{product: product, quantity: 100}
             ]) == {:error, :invalid_quantity}
    end

    test "pick-up instructions may be up to 500 characters" do
      # The column held only 255 until 2026-11-27, and the form fills the
      # instructions from the vendor's saved note, which may be 500.
      confirmed = confirm!(new_order().order)
      long_instructions = String.duplicate("x", 500)

      updated = schedule!(confirmed, %{instructions: long_instructions})
      assert updated.pickup_instructions == long_instructions
    end

    test "too-long pick-up details give an error, and nothing is saved" do
      confirmed = confirm!(new_order().order)

      for {key, field, length} <- [
            {:instructions, :pickup_instructions, 501},
            {:address, :pickup_address, 256},
            {:date, :pickup_date, 101},
            {:time, :pickup_time, 101}
          ] do
        details =
          Map.put(
            %{
              date: "",
              time: "",
              address: "123 Main St",
              instructions: "",
              completion_url: "http://localhost/complete"
            },
            key,
            String.duplicate("x", length)
          )

        assert {:error, %Ecto.Changeset{} = changeset} =
                 Orders.schedule_pickup(scope_for(confirmed, :vendor), confirmed, details)

        assert Keyword.has_key?(changeset.errors, field)
      end

      assert Orders.get_order!(confirmed.id).pickup_scheduled_at == nil
    end
  end

  describe "who may act" do
    test "someone with no part in the order is refused everything, and nothing changes" do
      %{order: order, artist: artist} = scheduled_order()
      product = product_fixture(artist_id: artist.id)
      before = order_state(order)

      # A logged-in stranger, a vendor of another artist, and a logged-out
      # visitor (no scope at all).
      outsider = Scope.for_user(user_fixture())
      other_vendor = Scope.for_user(Repo.get!(User, artist_fixture().user_id))

      for scope <- [outsider, other_vendor, nil] do
        results = try_everything(scope, order, product)

        for {function, result} <- results do
          assert {function, result} == {function, {:error, :unauthorized}}
        end
      end

      assert order_state(order) == before
    end

    test "the buyer can't confirm the order or schedule the pick-up" do
      %{order: order} = new_order()
      buyer = scope_for(order, :buyer)

      assert Orders.confirm_order(buyer, order) == {:error, :unauthorized}
      assert Orders.get_order!(order.id).status == :requested

      {:ok, confirmed} = Orders.confirm_order(scope_for(order, :vendor), order)

      assert Orders.schedule_pickup(buyer, confirmed, %{
               date: "",
               time: "",
               address: "Elsewhere",
               instructions: "",
               completion_url: "http://localhost/complete"
             }) == {:error, :unauthorized}

      assert Orders.get_order!(order.id).pickup_scheduled_at == nil
    end

    test "the vendor can't complete the purchase or start an order" do
      %{order: order, conversation: conversation, product: product} = scheduled_order()
      vendor = scope_for(order, :vendor)

      assert Orders.complete_pickup(vendor, order, order.complete_token) ==
               {:error, :unauthorized}

      assert Orders.get_order!(order.id).status == :confirmed

      assert Orders.create_order(vendor, conversation, [%{product: product, quantity: 1}]) ==
               {:error, :unauthorized}
    end

    test "an admin can cancel an order; it's recorded as from the platform" do
      %{order: order, conversation: conversation} = new_order()
      platform = ArtsyNeighbor.platform_name()

      assert {:ok, cancelled} = Orders.cancel_order(scope_for(order, :admin), order)
      assert cancelled.status == :cancelled

      [_requested, event] = Conversations.list_events_for_conversation(conversation.id)
      assert event.actor_type == :system
      assert event.body =~ "#{platform} cancelled the order"
    end

    # Neither of them made the change, so both are told: live, on their
    # inbox, and through last_event_at, which the unread dot is worked out
    # from after a reload (review finding of 2026-11-23).
    test "an admin's change reaches both buyer's and vendor's inbox" do
      %{order: order, conversation: conversation} = new_order()
      vendor_user_id = Repo.get!(Artist, order.artist_id).user_id

      # As if the conversation had last changed an hour ago.
      an_hour_ago = DateTime.utc_now() |> DateTime.add(-3600)

      Repo.update_all(
        from(c in Conversations.Conversation, where: c.id == ^conversation.id),
        set: [last_event_at: an_hour_ago]
      )

      Conversations.subscribe_to_user_conversations(order.buyer_id)
      Conversations.subscribe_to_user_conversations(vendor_user_id)

      {:ok, _} = Orders.cancel_order(scope_for(order, :admin), order)

      # One message per inbox: both subscriptions are in this test process.
      assert_receive {:conversation_updated, %{actor_type: :system}}
      assert_receive {:conversation_updated, %{actor_type: :system}}

      stamped = Repo.get!(Conversations.Conversation, conversation.id).last_event_at
      assert DateTime.compare(stamped, an_hour_ago) == :gt
    end

    test "an admin can remove items; removing the last one cancels the order" do
      %{order: order} = new_order(quantity: 2)
      admin = scope_for(order, :admin)
      item = sole_item(order)

      assert {:ok, _} = Orders.remove_order_item(admin, order, item.id)
      assert sole_item(order).quantity == 1

      item = sole_item(order)
      assert {:ok, cancelled} = Orders.remove_order_item(admin, order, item.id)
      assert cancelled.status == :cancelled
    end

    test "an admin is refused everything else" do
      %{order: order, artist: artist} = scheduled_order()
      product = product_fixture(artist_id: artist.id)
      before = order_state(order)

      results = try_everything(scope_for(order, :admin), order, product)

      for function <- [
            :confirm_order,
            :schedule_pickup,
            :cancel_pickup,
            :complete_pickup,
            :add_item_to_order,
            :increment_order_item
          ] do
        assert {function, results[function]} == {function, {:error, :unauthorized}}
      end

      # try_everything ends with remove_order_item and cancel_order, which
      # an admin may do, so the order is only compared before those.
      assert order_state(order).pickup_address == before.pickup_address
    end

    test "only the conversation's buyer can start an order, and not in a system conversation" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)
      items = [%{product: product, quantity: 1}]

      assert Orders.create_order(Scope.for_user(user_fixture()), conversation, items) ==
               {:error, :unauthorized}

      assert Orders.create_order(nil, conversation, items) == {:error, :unauthorized}

      {:ok, system_conversation} = Conversations.get_or_create_system_conversation(buyer.id)

      assert Orders.create_order(Scope.for_user(buyer), system_conversation, items) ==
               {:error, :unauthorized}

      assert Orders.list_orders_for_buyer(buyer.id) == []
    end
  end

  describe "which works can go in an order" do
    test "a work by another artist is refused, for buyer and vendor alike" do
      %{order: order, conversation: conversation, buyer: buyer} = new_order()
      someone_elses_work = product_fixture(artist_id: artist_fixture().id)

      for role <- [:buyer, :vendor] do
        assert Orders.add_item_to_order(scope_for(order, role), order, someone_elses_work) ==
                 {:error, :wrong_artist}
      end

      assert Orders.create_order(Scope.for_user(buyer), conversation, [
               %{product: someone_elses_work, quantity: 1}
             ]) == {:error, :wrong_artist}

      assert length(Orders.get_order!(order.id).items) == 1
    end

    test "a one-of-a-kind work can't be added twice or go above quantity 1" do
      artist = artist_fixture()
      unique = product_fixture(artist_id: artist.id, unique_work: true)

      %{order: order, buyer: buyer, conversation: conversation} =
        new_order(artist: artist, product: unique)

      item = sole_item(order)

      for role <- [:buyer, :vendor] do
        scope = scope_for(order, role)
        assert Orders.add_item_to_order(scope, order, unique) == {:error, :unique_work}
        assert Orders.increment_order_item(scope, order, item.id) == {:error, :unique_work}
      end

      assert sole_item(order).quantity == 1

      assert Orders.create_order(Scope.for_user(buyer), conversation, [
               %{product: unique, quantity: 2}
             ]) == {:error, :unique_work}
    end

    test "a work that isn't for sale is refused, for buyer and vendor alike" do
      %{order: order, conversation: conversation, buyer: buyer, artist: artist} = new_order()

      draft = product_fixture(artist_id: artist.id, status: :draft)
      paused = product_fixture(artist_id: artist.id, status: :unavailable)
      archived = product_fixture(artist_id: artist.id, status: :archived)

      for product <- [draft, paused, archived], role <- [:buyer, :vendor] do
        assert Orders.add_item_to_order(scope_for(order, role), order, product) ==
                 {:error, :not_available}
      end

      assert Orders.create_order(Scope.for_user(buyer), conversation, [
               %{product: draft, quantity: 1}
             ]) == {:error, :not_available}

      assert length(Orders.get_order!(order.id).items) == 1
    end

    # A work can be :available while its artist is paused only by a path
    # that skips the cascades; for_sale?/1 checks the artist too, like
    # Products.only_available/1.
    test "a work by an artist who isn't active is refused" do
      %{order: order, artist: artist} = new_order()
      other_work = product_fixture(artist_id: artist.id)

      artist
      |> ArtsyNeighbor.Artists.Artist.status_changeset(%{status: :inactive})
      |> Repo.update!()

      assert Orders.add_item_to_order(scope_for(order, :buyer), order, other_work) ==
               {:error, :not_available}
    end

    test "an item whose work stopped being for sale can't go up, but can still be removed" do
      %{order: order, product: product} = new_order(quantity: 2)

      {:ok, _} =
        Products.soft_delete_product(admin_scope_fixture(), Products.get_product!(product.id))

      item = sole_item(order)
      buyer = scope_for(order, :buyer)

      assert Orders.increment_order_item(buyer, order, item.id) == {:error, :not_available}
      assert {:ok, _} = Orders.remove_order_item(buyer, order, item.id)
      assert sole_item(order).quantity == 1
    end

    test "an order with no items is refused" do
      buyer = user_fixture()
      artist = artist_fixture()
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert Orders.create_order(Scope.for_user(buyer), conversation, []) == {:error, :no_items}
      assert Orders.list_orders_for_buyer(buyer.id) == []
    end

    # A profile an admin made without a user has no one to answer the
    # order. Placing one used to crash; now it is refused.
    test "an order with an artist profile no user owns is refused" do
      buyer = user_fixture()
      artist = artist_fixture(user_id: nil)
      product = product_fixture(artist_id: artist.id)
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert Orders.create_order(Scope.for_user(buyer), conversation, [
               %{product: product, quantity: 1}
             ]) == {:error, :no_owner}

      assert Orders.list_orders_for_buyer(buyer.id) == []
    end

    test "an ordinary work can still go above quantity 1" do
      %{order: order} = new_order()
      item = sole_item(order)

      assert {:ok, _} = Orders.increment_order_item(scope_for(order, :buyer), order, item.id)
      assert sole_item(order).quantity == 2
    end
  end

  # ---------------------------------------------------------------------------
  # Acting on the order as it is now (audit C-6, 2026-11-30)
  #
  # Every change locks the order and reads it again before deciding, so a
  # page holding an out-of-date order can't undo or contradict a change
  # someone else made meanwhile. These tests pass such an out-of-date
  # order on purpose. (Two changes at the very same moment can't be
  # tested here: in the test sandbox all of a test's database work goes
  # through one connection, so the lock never has to wait.)
  # ---------------------------------------------------------------------------
  describe "acting on the order as it is now" do
    test "the buyer can't complete an order the vendor cancelled meanwhile" do
      %{order: order} = new_order()
      confirm!(order)
      stale = Orders.get_order!(order.id)
      {:ok, _} = Orders.cancel_order(scope_for(stale, :vendor), stale)

      assert Orders.complete_pickup(
               scope_for(stale, :buyer),
               stale,
               stale.complete_token
             ) == {:error, :wrong_state}

      assert Orders.get_order!(order.id).status == :cancelled
    end

    test "the vendor can't cancel an order the buyer completed meanwhile" do
      %{order: order, conversation: conversation} = new_order()
      confirm!(order)
      stale = Orders.get_order!(order.id)
      complete!(stale)

      assert Orders.cancel_order(scope_for(stale, :vendor), stale) == {:error, :wrong_state}
      assert Orders.get_order!(order.id).status == :completed

      to_statuses =
        conversation.id
        |> Conversations.list_events_for_conversation()
        |> Enum.map(fn event -> event.to_status end)

      refute "cancelled" in to_statuses
    end

    test "a second confirm is refused and keeps the first pick-up link" do
      %{order: order} = new_order()
      first = confirm!(order)

      # `order` is still the :requested struct from before the confirm.
      assert Orders.confirm_order(scope_for(order, :vendor), order) == {:error, :wrong_state}
      assert Orders.get_order!(order.id).complete_token == first.complete_token
    end

    test "two additions made from the same out-of-date order both count" do
      %{order: order, artist: artist, product: product} = new_order(price: "50.00")
      stale = Orders.get_order!(order.id)
      second = product_fixture(artist_id: artist.id, price: "20.00")
      third = product_fixture(artist_id: artist.id, price: "30.00")

      {:ok, _} = Orders.add_item_to_order(scope_for(stale, :buyer), stale, second)
      {:ok, returned} = Orders.add_item_to_order(scope_for(stale, :vendor), stale, third)

      now = Orders.get_order!(order.id)
      product_ids = Enum.map(now.items, fn item -> item.product_id end)
      assert Enum.sort(product_ids) == Enum.sort([product.id, second.id, third.id])

      # The total matches the items: 50 + 20 + 30, plus the 5% fee.
      assert Decimal.equal?(now.subtotal, "100.00")
      assert Decimal.equal?(now.total, "105.00")

      # The order returned holds the new item rows, not the ones from
      # before the change.
      returned_ids = Enum.map(returned.items, fn item -> item.id end)
      now_ids = Enum.map(now.items, fn item -> item.id end)
      assert Enum.sort(returned_ids) == Enum.sort(now_ids)
    end

    test "a one-of-a-kind work can't get in twice through out-of-date orders" do
      %{order: order, artist: artist} = new_order()
      unique = product_fixture(artist_id: artist.id, unique_work: true)
      stale = Orders.get_order!(order.id)

      {:ok, _} = Orders.add_item_to_order(scope_for(stale, :buyer), stale, unique)

      assert Orders.add_item_to_order(scope_for(stale, :vendor), stale, unique) ==
               {:error, :unique_work}

      unique_items =
        Enum.filter(Orders.get_order!(order.id).items, fn item ->
          item.product_id == unique.id
        end)

      assert [%{quantity: 1}] = unique_items
    end

    test "a refused change posts no event and tells no one" do
      %{order: order, conversation: conversation} = new_order()
      stale = Orders.get_order!(order.id)
      {:ok, _} = Orders.cancel_order(scope_for(stale, :vendor), stale)
      events_before = Conversations.list_events_for_conversation(conversation.id)

      Conversations.subscribe_to_conversation(conversation.id)
      assert Orders.cancel_order(scope_for(stale, :buyer), stale) == {:error, :wrong_state}

      refute_received {:new_message, _}
      assert Conversations.list_events_for_conversation(conversation.id) == events_before
    end
  end

  # ---------------------------------------------------------------------------
  # What the buyer saw (audit C-7, 2026-11-30)
  #
  # The complete-purchase page shows the order as it was when it opened.
  # complete_pickup/3 takes that order and refuses if the order now holds
  # different works, quantities or prices, or has a different total.
  # ---------------------------------------------------------------------------
  describe "complete_pickup/3 and the order the buyer saw" do
    test "is refused if a work was added since the buyer saw the order" do
      %{order: order, artist: artist} = new_order()
      confirm!(order)
      seen = Orders.get_order!(order.id)
      extra = product_fixture(artist_id: artist.id, price: "20.00")
      {:ok, _} = Orders.add_item_to_order(scope_for(seen, :vendor), seen, extra)
      buyer = scope_for(seen, :buyer)

      assert Orders.complete_pickup(buyer, seen, seen.complete_token) ==
               {:error, :order_changed}

      assert Orders.get_order!(order.id).status == :confirmed

      # With the order as it is now, it completes.
      now = Orders.get_order!(order.id)
      assert {:ok, completed} = Orders.complete_pickup(buyer, now, now.complete_token)
      assert completed.status == :completed
    end

    test "is refused if a work was swapped for another of the same price" do
      %{order: order, artist: artist, product: product} = new_order(price: "50.00")
      confirm!(order)
      seen = Orders.get_order!(order.id)
      vendor = scope_for(seen, :vendor)

      other_work = product_fixture(artist_id: artist.id, price: "50.00")
      {:ok, _} = Orders.add_item_to_order(vendor, seen, other_work)

      with_both = Orders.get_order!(order.id)
      first_item = Enum.find(with_both.items, fn item -> item.product_id == product.id end)
      {:ok, _} = Orders.remove_order_item(vendor, with_both, first_item.id)

      # The same total as before, but not the same work.
      assert Decimal.equal?(Orders.get_order!(order.id).total, seen.total)

      assert Orders.complete_pickup(scope_for(seen, :buyer), seen, seen.complete_token) ==
               {:error, :order_changed}

      assert Orders.get_order!(order.id).status == :confirmed
    end

    test "the same amounts written differently count as the same" do
      %{order: order} = new_order(price: "50.00")
      confirm!(order)
      confirmed = Orders.get_order!(order.id)

      # The database has 50.00 and 52.50; a page could hold 50 and 52.5.
      seen = %{
        confirmed
        | total: Decimal.new("52.5"),
          items: Enum.map(confirmed.items, fn item -> %{item | unit_price: Decimal.new("50")} end)
      }

      assert {:ok, _} =
               Orders.complete_pickup(
                 scope_for(confirmed, :buyer),
                 seen,
                 confirmed.complete_token
               )
    end

    test "a wrong token is refused before the contents are looked at" do
      %{order: order} = new_order()
      confirm!(order)
      confirmed = Orders.get_order!(order.id)
      seen = %{confirmed | total: Decimal.new("1.00")}

      assert Orders.complete_pickup(scope_for(confirmed, :buyer), seen, "not-the-right-token") ==
               {:error, :invalid_token}
    end
  end

  # ---------------------------------------------------------------------------
  # Removing the artist (audit S-8, 2026-12-02)
  #
  # Artists.soft_delete_artist/1 cancels the artist's open orders
  # (Orders.cancel_open_orders_of_removed_artist/1), each with a message
  # from the platform in the order's conversation.
  # ---------------------------------------------------------------------------
  describe "removing the artist" do
    # The cancellation events of an order, oldest first.
    defp cancel_events(order) do
      Repo.all(
        from(e in ConversationEvent,
          where: e.order_id == ^order.id and e.to_status == "cancelled",
          order_by: [asc: e.id]
        )
      )
    end

    test "cancels their requested and confirmed orders, each with a message from the platform" do
      artist = artist_fixture()
      %{order: requested} = new_order(artist: artist, price: "50.00")
      %{order: confirmed} = new_order(artist: artist, quantity: 2)
      confirm!(confirmed)

      assert {:ok, removed} = Artists.soft_delete_artist(artist)
      assert removed.status == :removed

      assert Orders.get_order!(requested.id).status == :cancelled
      assert Orders.get_order!(confirmed.id).status == :cancelled

      platform = ArtsyNeighbor.platform_name()
      [requested_item] = Orders.get_order!(requested.id).items
      [event] = cancel_events(requested)

      assert event.body ==
               "#{platform} cancelled the order for #{requested_item.product_title}" <>
                 " — CA$#{requested.total}, because the artist's profile was removed from the site."

      assert event.actor_type == :system
      assert event.from_status == "requested"

      [confirmed_item] = Orders.get_order!(confirmed.id).items
      [event] = cancel_events(confirmed)
      assert event.body =~ "cancelled the order for #{confirmed_item.product_title} ×2"
      assert event.from_status == "confirmed"
    end

    test "leaves completed and already-cancelled orders alone, and other artists' orders" do
      artist = artist_fixture()

      %{order: completed} = new_order(artist: artist)
      confirm!(completed)
      done = Orders.get_order!(completed.id)
      {:ok, _} = Orders.complete_pickup(scope_for(done, :buyer), done, done.complete_token)

      %{order: cancelled} = new_order(artist: artist)
      {:ok, _} = Orders.cancel_order(scope_for(cancelled, :buyer), cancelled)

      %{order: elsewhere} = new_order()

      {:ok, _} = Artists.soft_delete_artist(artist)

      assert Orders.get_order!(completed.id).status == :completed
      assert cancel_events(completed) == []

      # Only the buyer's own cancellation, no second one.
      assert [%{actor_type: :buyer}] = cancel_events(cancelled)

      assert Orders.get_order!(elsewhere.id).status == :requested
    end

    test "tells the conversation page and both inboxes" do
      %{order: order, artist: artist, buyer: buyer, conversation: conversation} = new_order()
      Conversations.subscribe_to_conversation(conversation.id)
      Conversations.subscribe_to_user_conversations(buyer.id)
      Conversations.subscribe_to_user_conversations(artist.user_id)

      {:ok, _} = Artists.soft_delete_artist(artist)

      order_id = order.id
      assert_receive {:new_message, %ConversationEvent{order_id: ^order_id} = event}
      assert event.to_status == "cancelled"
      # One for the buyer's inbox, one for the vendor's.
      assert_receive {:conversation_updated, ^event}
      assert_receive {:conversation_updated, ^event}
    end

    test "restoring the artist doesn't bring the orders back" do
      %{order: order, artist: artist} = new_order()
      {:ok, removed} = Artists.soft_delete_artist(artist)
      {:ok, _restored} = Artists.restore_artist(removed)

      assert Orders.get_order!(order.id).status == :cancelled
    end

    test "a removed artist's works can't be ordered" do
      %{artist: artist, product: product} = new_order()
      {:ok, _} = Artists.soft_delete_artist(artist)

      buyer = user_fixture()
      {:ok, conversation} = Conversations.find_or_create_conversation(buyer.id, artist.id)

      assert Orders.create_order(Scope.for_user(buyer), conversation, [
               %{product: product, quantity: 1}
             ]) == {:error, :not_available}
    end
  end

  describe "a removed artist and orders" do
    test "can't act as the vendor on an order; the buyer still can" do
      %{order: order, artist: artist} = new_order()
      vendor_scope = scope_for(order, :vendor)

      # An open order of a removed profile shouldn't exist (the removal
      # cancels them); made here by changing the status directly, to
      # test the second line of defence.
      Repo.update_all(from(a in Artist, where: a.id == ^artist.id), set: [status: "removed"])

      assert Orders.confirm_order(vendor_scope, order) == {:error, :artist_removed}
      assert Orders.cancel_order(vendor_scope, order) == {:error, :artist_removed}
      assert Orders.get_order!(order.id).status == :requested

      assert {:ok, cancelled} = Orders.cancel_order(scope_for(order, :buyer), order)
      assert cancelled.status == :cancelled
    end

    test "an admin who is also the removed artist still acts as an admin" do
      %{order: order, artist: artist} = new_order()
      Repo.insert!(%Admin{user_id: artist.user_id})
      admin_vendor_scope = scope_for(order, :vendor)
      assert admin_vendor_scope.admin

      Repo.update_all(from(a in Artist, where: a.id == ^artist.id), set: [status: "removed"])

      # Confirming is for the vendor only, so refused...
      assert Orders.confirm_order(admin_vendor_scope, order) == {:error, :artist_removed}

      # ...but cancelling is allowed to admins, recorded as the platform's.
      assert {:ok, cancelled} = Orders.cancel_order(admin_vendor_scope, order)
      assert cancelled.status == :cancelled

      [event] =
        Repo.all(
          from(e in ConversationEvent,
            where: e.order_id == ^order.id and e.to_status == "cancelled"
          )
        )

      assert event.actor_type == :system
    end
  end
end
