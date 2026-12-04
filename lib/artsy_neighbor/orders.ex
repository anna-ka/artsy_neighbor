defmodule ArtsyNeighbor.Orders do
  require Logger
  import Ecto.Query, warn: false
  alias Ecto.Multi
  alias ArtsyNeighbor.Repo

  alias ArtsyNeighbor.Orders.Order
  alias ArtsyNeighbor.Orders.OrderItem
  alias ArtsyNeighbor.Conversations
  alias ArtsyNeighbor.Conversations.Conversation
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Accounts.Scope
  alias ArtsyNeighbor.Accounts.User
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Products.Product
  alias ArtsyNeighbor.Reviews.ReviewNotifier

  # The most of one work an order may hold (a module attribute, so it can
  # be used in a pattern's `when`).
  @max_quantity OrderItem.max_quantity()

  # ---------------------------------------------------------------------------
  # Who is acting
  #
  # Every function that changes an order takes the caller's scope
  # (`socket.assigns.current_scope`: the logged-in user, their artist
  # profile if they have one, and whether they are an admin) as its first
  # argument, and works out from it who is acting on this order:
  #
  #   :buyer  - the user is the order's buyer
  #   :vendor - the user's artist profile is the order's artist
  #   :admin  - neither, but the user is an admin
  #
  # Each function lists the roles it allows and returns
  # {:error, :unauthorized} for anyone else. Callers never pass a role in,
  # so no page can act as someone it isn't, or forget to check. A vendor
  # whose profile has been removed gets {:error, :artist_removed}
  # (refuse_removed_vendor/4).
  #
  # The functions that change orders without a scope are the two that
  # cancel open orders when an account is closed (only the admin pages
  # and the server console get there, never a buyer's or vendor's page):
  #   * cancel_open_orders_of_artist/2, a step of
  #     Artists.soft_delete_artist/1 and
  #     Artists.hide_artist_of_suspended_user/1, run inside their
  #     transaction;
  #   * cancel_open_orders_of_buyer/1, a step of Accounts.suspend_user/1
  #     and Accounts.soft_delete_user/1.
  # ---------------------------------------------------------------------------

  # The caller's role on this order, or nil if they have none. Buyer is
  # checked first, so an admin buying a work acts as its buyer.
  defp acting_role(%Scope{user: %User{id: user_id}} = scope, %Order{} = order) do
    cond do
      user_id == order.buyer_id -> :buyer
      scope.artist != nil and scope.artist.id == order.artist_id -> :vendor
      scope.admin -> :admin
      true -> nil
    end
  end

  # No scope (a logged-out visitor) or a scope without a user.
  defp acting_role(_scope, _order), do: nil

  # {:ok, role} if the caller's role on the order is one of allowed_roles,
  # {:error, :unauthorized} otherwise.
  defp authorize(scope, order, allowed_roles) do
    role = acting_role(scope, order)

    if role in allowed_roles do
      {:ok, role}
    else
      {:error, :unauthorized}
    end
  end

  # How a change is recorded in the conversation. An admin's change is
  # recorded as coming from the platform (actor_type :system), so both
  # buyer and vendor get the unread dot, and neither sees which admin it
  # was.
  defp event_actor_type(:admin), do: :system
  defp event_actor_type(role), do: role

  # The name a change's message starts with, e.g. "Buyer cancelled ...",
  # or the platform's name for an admin ("<platform> cancelled ...").
  defp actor_label(:buyer), do: "Buyer"
  defp actor_label(:vendor), do: "Vendor"
  defp actor_label(:admin), do: ArtsyNeighbor.platform_name()

  # Tells everyone about an order event that has just been saved: the
  # open conversation pages and the inboxes (through
  # Conversations.broadcast_order_event/2).
  #
  # An admin's change (actor_type :system) also moves the conversation's
  # last_event_at forward first, so buyer and vendor both see the unread
  # dot even if they weren't on the site at that moment. Buyer and vendor
  # changes don't do that yet: it would also mark the conversation unread
  # for the person who made the change (audit finding C-11, NOTES.md).
  defp announce_order_event(%ConversationEvent{} = event) do
    if event.actor_type == :system do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      Repo.update_all(
        from(c in Conversation, where: c.id == ^event.conversation_id),
        set: [last_event_at: now]
      )
    end

    Conversations.broadcast_order_event(event.conversation_id, event)
  end

  @doc """
  The buyer starts an order in their conversation with an artist.
  items is a list of %{product: product, quantity: integer}.
  Atomically inserts the order, order items, a system ConversationEvent,
  and stamps conversation.last_event_at.

  Only the conversation's buyer can do this. Returns
  - {:error, :unauthorized} for anyone else,
  - {:error, :no_items} if items is empty,
  - {:error, :wrong_artist} if a work isn't by the conversation's artist,
  - {:error, :not_available} if a work isn't for sale
    (Products.for_sale?/1),
  - {:error, :invalid_quantity} if a quantity isn't a positive integer
    or is above OrderItem.max_quantity/0,
  - {:error, :unique_work} if a one-of-a-kind work has quantity above 1,
  - {:error, :no_owner} if the artist profile has no owner (one an admin
    made without a user): no one could answer the order,
  - {:error, :unauthorized} also if the buyer's account has meanwhile
    been suspended or removed (see lock_buyer_placing_order/1).
  """
  def create_order(scope, %Conversation{} = conversation, items, delivery_method \\ :pickup) do
    cond do
      not conversation_buyer?(scope, conversation) ->
        {:error, :unauthorized}

      items == [] ->
        {:error, :no_items}

      Enum.any?(items, fn %{product: p} -> p.artist_id != conversation.artist_id end) ->
        {:error, :wrong_artist}

      Enum.any?(items, fn %{product: p} -> not Products.for_sale?(p.id) end) ->
        {:error, :not_available}

      Enum.any?(items, fn %{quantity: q} -> not valid_quantity?(q) end) ->
        {:error, :invalid_quantity}

      Enum.any?(items, fn %{product: p, quantity: q} -> p.unique_work and q > 1 end) ->
        {:error, :unique_work}

      not artist_has_owner?(conversation.artist_id) ->
        {:error, :no_owner}

      true ->
        buyer = scope.user
        do_create_order(conversation, buyer, items, delivery_method)
    end
  end

  @doc """
  Whether a new order for `product` could be made at all, before
  anything is made for it: the work is for sale (`Products.for_sale?/1`,
  which also needs its artist's profile `:active`) and the artist
  profile has an owner. The same two checks `create_order/4` makes (it
  makes them again, as things can change in between).

  Used by "Request to buy" before it starts a new conversation, so a
  click that can't lead to an order leaves no empty conversation behind
  and doesn't use up the buyer's limit of new conversations.

  Returns `:ok`, `{:error, :not_available}` or `{:error, :no_owner}`.
  """
  def check_orderable(%Product{} = product) do
    cond do
      not Products.for_sale?(product.id) -> {:error, :not_available}
      not artist_has_owner?(product.artist_id) -> {:error, :no_owner}
      true -> :ok
    end
  end

  # The order's artist, if their profile is :active, read with a share
  # lock that is held until the order is saved; {:error, :not_available}
  # otherwise (the same answer as for a work that isn't for sale).
  #
  # Removing a profile (Artists.soft_delete_artist/1) locks the same row
  # for update and then cancels the artist's open orders, so the two wait
  # for each other: either the order is saved first and the removal then
  # cancels it, or the removal comes first and the order is refused.
  # Without the lock, an order placed at the very moment of the removal
  # could be saved after the cancelling and stay open.
  defp lock_artist_taking_orders(artist_id) do
    artist =
      Artist
      |> where([a], a.id == ^artist_id)
      |> lock("FOR SHARE")
      |> Repo.one()

    case artist do
      %Artist{status: :active} -> {:ok, artist}
      _hidden_removed_or_deleted -> {:error, :not_available}
    end
  end

  # The buyer, if their account is :active, read with a share lock that
  # is held until the order is saved; {:error, :unauthorized} otherwise.
  #
  # The page placing the order may have been opened before the buyer's
  # account was suspended or removed, so the account is checked here, as
  # it is now. Suspending or removing it (Accounts.suspend_user/1) first
  # changes the user's row, which waits for this lock, and only then
  # cancels the buyer's open orders: either the order is saved first and
  # then cancelled, or it is refused. (Taken after the artist's row: the
  # artist always comes first, see "Lock order" in Artists.)
  defp lock_buyer_placing_order(buyer_id) do
    buyer =
      User
      |> where([u], u.id == ^buyer_id)
      |> lock("FOR SHARE")
      |> Repo.one()

    case buyer do
      %User{status: :active} -> {:ok, buyer}
      _suspended_removed_or_deleted -> {:error, :unauthorized}
    end
  end

  # True if the artist profile belongs to a user (its user_id is set).
  defp artist_has_owner?(artist_id) do
    Repo.exists?(from(a in Artist, where: a.id == ^artist_id and not is_nil(a.user_id)))
  end

  # A whole number from 1 to OrderItem.max_quantity/0.
  defp valid_quantity?(quantity) do
    is_integer(quantity) and quantity > 0 and quantity <= @max_quantity
  end

  # True if the scope's user is the buyer of this (buyer-artist)
  # conversation. A system conversation has no buyer, so it's never true.
  defp conversation_buyer?(%Scope{user: %User{id: user_id}}, conversation) do
    conversation.conversation_type != :system and conversation.buyer_id == user_id
  end

  defp conversation_buyer?(_scope, _conversation), do: false

  # The actual order-creation work, split out from create_order/4 so its
  # checks above can short-circuit before any of this runs. Builds
  # the Order, its OrderItem rows, and the "requested" ConversationEvent in
  # one Multi so a failure partway through (e.g. a duplicate item) leaves no
  # partial order behind. Its first steps lock the artist's row and the
  # buyer's (see lock_artist_taking_orders/1 and
  # lock_buyer_placing_order/1 above).
  defp do_create_order(conversation, buyer, items, delivery_method) do
    {subtotal, platform_fee, total} = calculate_totals(items)

    Multi.new()
    |> Multi.run(:artist, fn _repo, _changes ->
      lock_artist_taking_orders(conversation.artist_id)
    end)
    |> Multi.run(:buyer, fn _repo, _changes ->
      lock_buyer_placing_order(buyer.id)
    end)
    |> Multi.insert(:order, fn %{artist: artist} ->
      Order.changeset(%Order{}, %{
        conversation_id: conversation.id,
        buyer_id: buyer.id,
        artist_id: artist.id,
        status: :requested,
        delivery_method: delivery_method,
        subtotal: subtotal,
        platform_fee: platform_fee,
        total: total,
        artist_name: artist.nickname
      })
    end)
    |> Multi.run(:order_items, fn _repo, %{order: order} ->
      results =
        Enum.map(items, fn %{product: product, quantity: quantity} ->
          %OrderItem{}
          |> OrderItem.changeset(%{
            order_id: order.id,
            product_id: product.id,
            quantity: quantity,
            unit_price: product.price,
            product_title: product.title,
            return_policy_snapshot:
              "All sales final unless item is significantly not as described."
          })
          |> Repo.insert()
        end)

      case Enum.find(results, fn {k, _} -> k == :error end) do
        nil -> {:ok, Enum.map(results, fn {:ok, item} -> item end)}
        {:error, changeset} -> {:error, changeset}
      end
    end)
    |> Multi.run(:event, fn _repo, %{order: order} ->
      item_summary =
        case items do
          [%{product: p, quantity: 1}] -> p.title
          [%{product: p, quantity: q}] -> "#{p.title} ×#{q}"
          _ -> "#{length(items)} items"
        end

      %ConversationEvent{event_type: :status_change}
      |> ConversationEvent.status_change_changeset(%{
        conversation_id: conversation.id,
        actor_type: :buyer,
        actor_id: buyer.id,
        order_id: order.id,
        to_status: "requested",
        body: "Buyer requested to purchase #{item_summary} — CA$#{total}"
      })
      |> Repo.insert()
    end)
    |> Multi.run(:stamp_conversation, fn _repo, _changes ->
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      Repo.update_all(
        from(c in Conversation, where: c.id == ^conversation.id),
        set: [last_event_at: now]
      )

      {:ok, :stamped}
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{order: order, event: event}} ->
        announce_order_event(event)
        {:ok, order}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # One change at a time (audit C-6)
  #
  # Buyer and vendor often look at the same order at the same moment
  # (both on their phones at the pick-up), and both may press a button.
  # So every change to an existing order goes through with_locked_order/4,
  # which
  #
  #   1. locks the order's row (SELECT ... FOR UPDATE) as the first step
  #      of the change's transaction. A second change to the same order
  #      waits there until the first one has finished;
  #   2. reads the order and its items again after taking the lock, and
  #      hands that to the change. The change decides from it, never from
  #      the struct the page passed in, which may be stale: an order that
  #      was cancelled or completed meanwhile gives {:error, :wrong_state}.
  #      The role is checked on the locked row too;
  #   3. tells the conversation pages and inboxes about the change only
  #      after the transaction has committed, so nobody hears about a
  #      change that was then undone.
  #
  # The works an item refers to are read without a lock: if the vendor
  # pauses a work at the moment someone adds it, the result is the same as
  # if the work had been added a moment earlier, which is allowed.
  #
  # Deadlocks: saving item rows also takes a light lock on each work they
  # point to (Postgres does that for every foreign key). An admin
  # hard-deleting one of those works, or their artist, at that very moment
  # can end up waiting for this change while this change waits for the
  # delete. Postgres notices such a circle and undoes one of the two. If it
  # undoes the order change, with_locked_order/4 returns {:error, :busy}
  # and the person can simply try again (instead of the page crashing).
  # Hard deletes are admin/testing-only, so this should be very rare.
  # ---------------------------------------------------------------------------

  # Runs `change` on the order as it is now, locked until the transaction
  # ends, if the caller's role on it is one of allowed_roles.
  #
  # `change` gets the locked order (with its items) and the caller's role.
  # It returns {:ok, %{order: order, event: event}}, the changed order and
  # the conversation event that records the change, or {:error, reason},
  # which undoes everything it wrote.
  #
  # Returns what `change` returned, after announcing the event; or
  # {:error, :not_found} if the order no longer exists,
  # {:error, :unauthorized}, or {:error, :busy} after a deadlock.
  defp with_locked_order(scope, order_id, allowed_roles, change) do
    case locked_transaction(scope, order_id, allowed_roles, change) do
      {:ok, %{event: event}} = result ->
        announce_order_event(event)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The transaction part of with_locked_order/4, kept apart so that only
  # the transaction is inside the `rescue` (not the announcement after it).
  defp locked_transaction(scope, order_id, allowed_roles, change) do
    Repo.transact(fn ->
      case lock_order(order_id) do
        nil ->
          {:error, :not_found}

        locked ->
          with {:ok, role} <- authorize(scope, locked, allowed_roles),
               {:ok, role} <- refuse_removed_vendor(scope, role, locked.artist_id, allowed_roles) do
            change.(Repo.preload(locked, :items), role)
          end
      end
    end)
  rescue
    # Postgres undid this change to break a deadlock (see "Deadlocks"
    # above). Everything it wrote is already undone; any other database
    # error is raised again as before.
    error in Postgrex.Error ->
      case error.postgres do
        %{code: :deadlock_detected} ->
          Logger.warning("[Orders] change to order #{order_id} undone after a deadlock")
          {:error, :busy}

        _ ->
          reraise error, __STACKTRACE__
      end
  end

  # A vendor whose artist profile has been removed from the site
  # (Artists.soft_delete_artist/1) can no longer change any order:
  # {:error, :artist_removed}. Their open orders were cancelled with the
  # removal, so this is a second line of defence. An admin who is also
  # that artist still acts as an admin where the change allows admins
  # (as in Products). Returns {:ok, role}, the role to act in.
  #
  # The status is read as it is now, without a lock: a removal takes the
  # artist's row before the orders' rows, and taking them here in the
  # other order could make the two wait for each other.
  defp refuse_removed_vendor(scope, :vendor, artist_id, allowed_roles) do
    removed? =
      Repo.exists?(from(a in Artist, where: a.id == ^artist_id and a.status == :removed))

    cond do
      not removed? -> {:ok, :vendor}
      Scope.admin?(scope) and :admin in allowed_roles -> {:ok, :admin}
      true -> {:error, :artist_removed}
    end
  end

  defp refuse_removed_vendor(_scope, role, _artist_id, _allowed_roles), do: {:ok, role}

  # Locks the order's row until the surrounding transaction ends and
  # returns the order as it is now, or nil if it no longer exists.
  defp lock_order(order_id) do
    Order
    |> where([o], o.id == ^order_id)
    |> lock("FOR UPDATE")
    |> Repo.one()
  end

  # Saves the conversation event that records a change to `order`.
  # attrs holds the rest: actor_type, to_status, body, and from_status
  # where there is one.
  defp insert_order_event(%Order{} = order, attrs) do
    event_attrs =
      Map.merge(%{conversation_id: order.conversation_id, order_id: order.id}, attrs)

    %ConversationEvent{event_type: :status_change}
    |> ConversationEvent.status_change_changeset(event_attrs)
    |> Repo.insert()
  end

  @doc """
  Vendor confirms the order. Generates a pickup token and posts a system event.
  Only works when the order is in :requested state ({:error, :wrong_state}
  otherwise, e.g. if it was confirmed or cancelled meanwhile).
  Only the order's vendor can confirm it; {:error, :unauthorized} otherwise.
  """
  def confirm_order(scope, %Order{} = order) do
    with {:ok, %{order: confirmed}} <-
           with_locked_order(scope, order.id, [:vendor], fn locked, _role ->
             do_confirm_order(locked)
           end) do
      {:ok, confirmed}
    end
  end

  defp do_confirm_order(%Order{status: :requested} = order) do
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    changeset =
      Order.changeset(order, %{
        status: :confirmed,
        complete_token: token,
        complete_token_at: now
      })

    with {:ok, confirmed} <- Repo.update(changeset),
         {:ok, event} <-
           insert_order_event(confirmed, %{
             actor_type: :vendor,
             from_status: "requested",
             to_status: "confirmed",
             body:
               "Order confirmed — CA$#{confirmed.total}. I'll send you the pickup link when you're ready."
           }) do
      {:ok, %{order: confirmed, event: event}}
    end
  end

  defp do_confirm_order(%Order{}), do: {:error, :wrong_state}

  @doc """
  Buyer completes the pickup by providing the token from the vendor.
  Uses constant-time comparison to prevent timing attacks.

  order_seen is the order as the buyer saw it on the complete-purchase
  page, with its items loaded (as get_order!/1 returns it). Its id says
  which order to complete, and its items and total are what the buyer
  agreed to. If the order now holds different works, quantities or
  prices, or has a different total (the vendor changed it after the page
  opened), nothing is done and {:error, :order_changed} is returned, so
  the page can show the order as it is now and ask again (audit C-7).

  Only the order's buyer can complete it; {:error, :unauthorized} otherwise.
  Also returns {:error, :invalid_token} for a wrong token, and
  {:error, :wrong_state} if the order is no longer :confirmed.
  """
  def complete_pickup(scope, %Order{} = order_seen, token) do
    result =
      with_locked_order(scope, order_seen.id, [:buyer], fn locked, _role ->
        do_complete_pickup(locked, token, order_seen)
      end)

    case result do
      {:ok, %{order: completed}} ->
        # Review messages and emails are sent after the commit. A failure
        # here should not undo a completed order. The emails never crash
        # (a failed one is logged by Mailer.send_email/3), so the buyer
        # still sees the completed order.
        send_review_requests(completed)
        {:ok, completed}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # `order` is the locked order, as it is now; `order_seen` is the one the
  # buyer saw.
  defp do_complete_pickup(%Order{complete_token: nil}, _token, _order_seen),
    do: {:error, :invalid_token}

  defp do_complete_pickup(
         %Order{status: :confirmed, delivery_method: :pickup} = order,
         token,
         order_seen
       ) do
    cond do
      not Plug.Crypto.secure_compare(order.complete_token, token) ->
        {:error, :invalid_token}

      contents(order) != contents(order_seen) ->
        {:error, :order_changed}

      true ->
        now = DateTime.utc_now() |> DateTime.truncate(:second)

        with {:ok, completed} <-
               Repo.update(Order.changeset(order, %{status: :completed, completed_at: now})),
             {:ok, event} <-
               insert_order_event(completed, %{
                 actor_type: :buyer,
                 from_status: "confirmed",
                 to_status: "completed",
                 body: "Pickup completed — thank you!"
               }) do
          {:ok, %{order: completed, event: event}}
        end
    end
  end

  # Catch-all also covers delivery_method: :delivery orders — there is no
  # completion flow for delivery yet (only :pickup is implemented), so a
  # :confirmed delivery order lands here and gets :wrong_state rather than
  # silently doing nothing. Build a real delivery-completion clause above
  # this one when that feature is implemented.
  defp do_complete_pickup(%Order{}, _token, _order_seen), do: {:error, :wrong_state}

  # What the buyer agrees to when completing: the order's items as a
  # sorted list of {work, quantity, price}, and its total. Two orders with
  # the same contents give equal values, whatever the order of their item
  # rows. Decimal.normalize/1 writes each amount one way only (50.00 and
  # 50.0 both become the same value), so they can be compared with ==.
  # The order's items must be loaded.
  defp contents(%Order{items: items, total: total}) when is_list(items) do
    item_list =
      items
      |> Enum.map(fn item ->
        {item.product_id, item.quantity, Decimal.normalize(item.unit_price)}
      end)
      |> Enum.sort()

    {item_list, Decimal.normalize(total)}
  end

  # Asks buyer and vendor of a just-completed order for their reviews: a
  # message in each one's system inbox, and an email to each.
  defp send_review_requests(%Order{} = order) do
    base_url = ArtsyNeighborWeb.Endpoint.url()
    buyer_review_url = "#{base_url}/orders/#{order.id}/review/vendor"
    vendor_review_url = "#{base_url}/vendor/orders/#{order.id}/review/buyer"

    vendor_user_id =
      Repo.one(from(a in Artist, where: a.id == ^order.artist_id, select: a.user_id))

    # Each email goes to the person's address as it is now (they may
    # have changed it since ordering), read from their user row. The
    # order keeps no copy of either address. The vendor's email names
    # the buyer by username, never by email.
    buyer = Repo.get!(User, order.buyer_id)
    vendor_user = vendor_user_id && Repo.get(User, vendor_user_id)

    send_review_request_messages(
      order.buyer_id,
      vendor_user_id,
      buyer_review_url,
      vendor_review_url
    )

    ReviewNotifier.deliver_review_request_buyer(
      order.id,
      buyer.email,
      order.artist_name,
      buyer_review_url
    )

    # A profile an admin made with no owner has no one to email.
    if vendor_user do
      ReviewNotifier.deliver_review_request_vendor(
        order.id,
        vendor_user.email,
        buyer.username,
        vendor_review_url
      )
    end
  end

  # Posts a private review-request message to each party's system inbox.
  # System conversations are created on demand if the user doesn't have one yet.
  # Called after the order transaction commits so a messaging failure never
  # rolls back a completed order.
  defp send_review_request_messages(buyer_user_id, vendor_user_id, buyer_url, vendor_url) do
    platform = ArtsyNeighbor.platform_name()
    days = ArtsyNeighbor.Reviews.review_window_days()

    with {:ok, buyer_conv} <- Conversations.get_or_create_system_conversation(buyer_user_id),
         {:ok, vendor_conv} <- Conversations.get_or_create_system_conversation(vendor_user_id) do
      Conversations.post_system_message(buyer_conv, """
      Your order is complete! You have #{days} days to share your experience.

      Leave a review of your vendor here:
      #{buyer_url}

      — #{platform}
      """)

      Conversations.post_system_message(vendor_conv, """
      Your order is complete! You have #{days} days to review your buyer.

      Leave a review of your buyer here:
      #{vendor_url}

      — #{platform}
      """)
    else
      {:error, reason} ->
        Logger.error(
          "[Orders] send_review_request_messages failed — buyer_user_id=#{buyer_user_id} vendor_user_id=#{vendor_user_id} reason=#{inspect(reason)}"
        )
    end

    :ok
  end

  @doc """
  Adds a product to an open order, incrementing its quantity if already present
  or appending a new line item at the current product price.
  The order's buyer or vendor can do this (either can add items in person).
  Returns
  - {:error, :unauthorized} for anyone else,
  - {:error, :wrong_state} if the order is no longer open,
  - {:error, :wrong_artist} if the work isn't by the order's artist,
  - {:error, :not_available} if the work isn't for sale
    (Products.for_sale?/1; the vendor can't add a draft, paused or
    archived work either),
  - {:error, :unique_work} if it's a one-of-a-kind work already in the order,
  - {:error, :quantity_limit} if the order already holds
    OrderItem.max_quantity/0 of it.
  """
  def add_item_to_order(scope, %Order{} = order, product) do
    with {:ok, %{order: changed}} <-
           with_locked_order(scope, order.id, [:buyer, :vendor], fn locked, role ->
             do_add_item_to_order(locked, product, role)
           end) do
      {:ok, changed}
    end
  end

  # `order` is the locked order, with its items as they are now
  # (with_locked_order/4).
  defp do_add_item_to_order(%Order{status: status} = order, product, role)
       when status in [:requested, :confirmed] do
    already_in_order = Enum.find(order.items, fn item -> item.product_id == product.id end)

    cond do
      product.artist_id != order.artist_id ->
        {:error, :wrong_artist}

      not Products.for_sale?(product.id) ->
        {:error, :not_available}

      product.unique_work and already_in_order != nil ->
        {:error, :unique_work}

      already_in_order != nil and already_in_order.quantity >= @max_quantity ->
        {:error, :quantity_limit}

      true ->
        specs =
          case already_in_order do
            nil ->
              to_specs(order.items) ++
                [
                  %{
                    product_id: product.id,
                    product_title: product.title,
                    quantity: 1,
                    unit_price: product.price
                  }
                ]

            found ->
              Enum.map(order.items, fn item ->
                spec = to_spec(item)
                if item.id == found.id, do: %{spec | quantity: spec.quantity + 1}, else: spec
              end)
          end

        {_, _, total} = calculate_totals_from_specs(specs)

        do_amend(
          order,
          specs,
          role,
          "#{actor_label(role)} added #{product.title} to the order — new total CA$#{total}"
        )
    end
  end

  defp do_add_item_to_order(%Order{}, _product, _role), do: {:error, :wrong_state}

  @doc """
  Removes one unit of an order item (decrements quantity, or removes the line
  entirely if quantity is 1). Cancels the whole order if no items remain.
  The order's buyer or vendor, or an admin, can do this;
  {:error, :unauthorized} for anyone else. {:error, :wrong_state} if the
  order is no longer open, {:error, :not_found} if the item is no longer
  in it.
  """
  def remove_order_item(scope, %Order{} = order, order_item_id) do
    with {:ok, %{order: changed}} <-
           with_locked_order(scope, order.id, [:buyer, :vendor, :admin], fn locked, role ->
             do_remove_order_item(locked, order_item_id, role)
           end) do
      {:ok, changed}
    end
  end

  # `order` is the locked order, with its items as they are now
  # (with_locked_order/4).
  defp do_remove_order_item(%Order{status: status} = order, order_item_id, role)
       when status in [:requested, :confirmed] do
    case Enum.find(order.items, fn item -> item.id == order_item_id end) do
      nil ->
        {:error, :not_found}

      item ->
        if item.quantity > 1 do
          new_qty = item.quantity - 1

          specs =
            Enum.map(order.items, fn i ->
              spec = to_spec(i)
              if i.id == item.id, do: %{spec | quantity: new_qty}, else: spec
            end)

          {_, _, total} = calculate_totals_from_specs(specs)

          do_amend(
            order,
            specs,
            role,
            "#{actor_label(role)} decremented quantity of #{item.product_title} to #{new_qty}. New total: CA$#{total}"
          )
        else
          specs =
            order.items
            |> Enum.reject(fn i -> i.id == order_item_id end)
            |> to_specs()

          if Enum.empty?(specs) do
            do_cancel_order(order, role)
          else
            {_, _, total} = calculate_totals_from_specs(specs)

            do_amend(
              order,
              specs,
              role,
              "#{actor_label(role)} removed #{item.product_title} from the order — new total CA$#{total}"
            )
          end
        end
    end
  end

  defp do_remove_order_item(%Order{}, _item_id, _role), do: {:error, :wrong_state}

  @doc """
  Increments the quantity of an existing order item by 1, keeping the snapshot price.
  The order's buyer or vendor can do this. Returns
  - {:error, :unauthorized} for anyone else,
  - {:error, :wrong_state} if the order is no longer open,
  - {:error, :not_found} if the item is no longer in the order,
  - {:error, :unique_work} if the item is a one-of-a-kind work (there is
    only one of it, so its quantity stays 1),
  - {:error, :not_available} if the work is no longer for sale (it can
    still be removed from the order),
  - {:error, :quantity_limit} if the order already holds
    OrderItem.max_quantity/0 of it.
  """
  def increment_order_item(scope, %Order{} = order, order_item_id) do
    with {:ok, %{order: changed}} <-
           with_locked_order(scope, order.id, [:buyer, :vendor], fn locked, role ->
             do_increment_order_item(locked, order_item_id, role)
           end) do
      {:ok, changed}
    end
  end

  # `order` is the locked order, with its items as they are now
  # (with_locked_order/4).
  defp do_increment_order_item(%Order{status: status} = order, order_item_id, role)
       when status in [:requested, :confirmed] do
    # The items' products too, to see whether a work is one of a kind.
    order = Repo.preload(order, items: :product)

    case Enum.find(order.items, fn item -> item.id == order_item_id end) do
      nil ->
        {:error, :not_found}

      %OrderItem{product: %{unique_work: true}} ->
        {:error, :unique_work}

      %OrderItem{quantity: quantity} when quantity >= @max_quantity ->
        {:error, :quantity_limit}

      item ->
        if Products.for_sale?(item.product_id) do
          increment_item(order, item, role)
        else
          {:error, :not_available}
        end
    end
  end

  defp do_increment_order_item(%Order{}, _item_id, _role), do: {:error, :wrong_state}

  # One more unit of an item already in the order, at its snapshot price.
  defp increment_item(order, item, role) do
    new_qty = item.quantity + 1

    specs =
      Enum.map(order.items, fn i ->
        spec = to_spec(i)
        if i.id == item.id, do: %{spec | quantity: new_qty}, else: spec
      end)

    {_, _, total} = calculate_totals_from_specs(specs)

    do_amend(
      order,
      specs,
      role,
      "#{actor_label(role)} incremented quantity of #{item.product_title} to #{new_qty}. New total: CA$#{total}"
    )
  end

  @doc """
  Cancels an order. The order's buyer or vendor, or an admin, can do this;
  {:error, :unauthorized} for anyone else.
  Posts a system ConversationEvent recording who cancelled.
  Only allowed while the order is still open (:requested or :confirmed) —
  a :completed order cannot be retroactively cancelled
  ({:error, :wrong_state}, also when it was completed a moment ago).
  """
  def cancel_order(scope, %Order{} = order) do
    with {:ok, %{order: cancelled}} <-
           with_locked_order(scope, order.id, [:buyer, :vendor, :admin], fn locked, role ->
             do_cancel_order(locked, role)
           end) do
      {:ok, cancelled}
    end
  end

  # `order` is the locked order, with its items as they are now
  # (with_locked_order/4). Also used by do_remove_order_item/3 when the
  # last item goes.
  defp do_cancel_order(order, role), do: do_cancel_order(order, role, nil)

  # The same, with the reason added at the end of the conversation's
  # message ("..., because ..."), or no reason when `because` is nil.
  defp do_cancel_order(%Order{status: status} = order, role, because)
       when status in [:requested, :confirmed] do
    item_summary =
      case order.items do
        [%{product_title: title, quantity: 1}] -> title
        [%{product_title: title, quantity: q}] -> "#{title} ×#{q}"
        items -> "#{length(items)} items"
      end

    body = "#{actor_label(role)} cancelled the order for #{item_summary} — CA$#{order.total}"

    body =
      case because do
        nil -> body
        reason -> "#{body}, #{reason}."
      end

    with {:ok, cancelled} <- Repo.update(Order.changeset(order, %{status: :cancelled})),
         {:ok, event} <-
           insert_order_event(cancelled, %{
             actor_type: event_actor_type(role),
             from_status: to_string(order.status),
             to_status: "cancelled",
             body: body
           }) do
      {:ok, %{order: cancelled, event: event}}
    end
  end

  defp do_cancel_order(%Order{}, _role, _because), do: {:error, :wrong_state}

  @doc """
  Cancels every open order (:requested or :confirmed) of an artist whose
  profile is being removed, or whose account is being suspended, each
  with a message in the order's conversation from the platform, e.g.
  "<platform> cancelled the order for Heron at dusk — CA$180, because
  the artist's profile was removed from the site." `reason` picks the end
  of the message:

    * `:profile_removed` - "because the artist's profile was removed
      from the site" (Artists.soft_delete_artist/1);
    * `:account_problem` - "because there is a problem with the artist's
      account" (Artists.hide_artist_of_suspended_user/1; it doesn't
      tell buyers that the account was suspended).

  A later restore of the profile or the account doesn't bring the orders
  back.

  Takes no scope, unlike most functions here that change orders (see
  "Who is acting"): only those two Artists functions call it, never a
  page. Runs inside the caller's transaction, after the caller has
  locked the artist's row (so no new order can be placed meanwhile: see
  lock_artist_taking_orders/1). It locks the orders too, as
  with_locked_order/4 does, so a buyer or vendor pressing a button on one
  of them at that moment waits, and then finds the order cancelled.

  It tells no one: it returns {:ok, events}, the conversation events it
  saved, and the caller passes them to announce_order_events/1 once its
  transaction has committed. Returns {:error, reason} if a save fails;
  the caller then undoes the whole transaction.
  """
  def cancel_open_orders_of_artist(artist_id, reason)
      when reason in [:profile_removed, :account_problem] do
    because =
      case reason do
        :profile_removed -> "because the artist's profile was removed from the site"
        :account_problem -> "because there is a problem with the artist's account"
      end

    Order
    |> where([o], o.artist_id == ^artist_id and o.status in [:requested, :confirmed])
    |> lock_open_orders()
    |> cancel_each_by_platform(because, [])
  end

  @doc """
  Cancels every open order (:requested or :confirmed) of a buyer whose
  account is being suspended or removed, each with a message in the
  order's conversation from the platform, e.g. "<platform> cancelled the
  order for Heron at dusk — CA$180, because there is a problem with the
  buyer's account." (The vendor would otherwise wait for a buyer who can
  no longer log in.) A later restore of the account doesn't bring the
  orders back.

  Takes no scope (see "Who is acting"): only Accounts.suspend_user/1 and
  Accounts.soft_delete_user/1 call it, after the user's status has
  changed, so the buyer can no longer place an order
  (lock_buyer_placing_order/1). Runs in its own transaction, the orders
  locked as with_locked_order/4 does, and tells the conversation pages
  and inboxes once it has committed.

  Returns {:ok, number_of_orders_cancelled}, or {:error, reason} if a
  save fails (then no order is cancelled).
  """
  def cancel_open_orders_of_buyer(buyer_id) do
    because = "because there is a problem with the buyer's account"

    result =
      Repo.transact(fn ->
        Order
        |> where([o], o.buyer_id == ^buyer_id and o.status in [:requested, :confirmed])
        |> lock_open_orders()
        |> cancel_each_by_platform(because, [])
      end)

    case result do
      {:ok, events} ->
        announce_order_events(events)
        {:ok, length(events)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The orders of `query`, oldest first, locked until the transaction
  # ends, with their items as they are now. Always locked in the order of
  # their ids, so two of these running at once take turns instead of
  # deadlocking.
  defp lock_open_orders(query) do
    query
    |> order_by([o], asc: o.id)
    |> lock("FOR UPDATE")
    |> Repo.all()
    |> Repo.preload(:items)
  end

  # Cancels the orders one by one, collecting each one's event; stops at
  # the first error. The platform cancels them, as an admin would
  # (role :admin: the message starts with the platform's name, and buyer
  # and vendor both get the unread dot).
  defp cancel_each_by_platform([], _because, events) do
    {:ok, Enum.reverse(events)}
  end

  defp cancel_each_by_platform([order | rest], because, events) do
    case do_cancel_order(order, :admin, because) do
      {:ok, %{event: event}} -> cancel_each_by_platform(rest, because, [event | events])
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Tells the conversation pages and inboxes about order events saved in a
  transaction that has now committed (see
  cancel_open_orders_of_artist/2).
  """
  def announce_order_events(events) do
    Enum.each(events, fn event -> announce_order_event(event) end)
  end

  @doc """
  Schedules a pick-up for a confirmed order. Saves the pickup details on the order
  and posts a status_change event with the completion link.
  details is a map with keys: date, time, address, instructions, completion_url.
  date and time may be blank — some vendors/buyers agree on a time informally
  in chat rather than through this form.
  Returns {:ok, event} (the posted event, not the order).
  Only the order's vendor can do this; {:error, :unauthorized} otherwise.
  {:error, :wrong_state} if the order is no longer :confirmed.
  """
  def schedule_pickup(scope, %Order{} = order, details) do
    with {:ok, %{event: event}} <-
           with_locked_order(scope, order.id, [:vendor], fn locked, _role ->
             do_schedule_pickup(locked, details)
           end) do
      {:ok, event}
    end
  end

  defp do_schedule_pickup(%Order{status: :confirmed} = order, details) do
    %{
      date: date,
      time: time,
      address: address,
      instructions: instructions,
      completion_url: completion_url
    } = details

    now = DateTime.utc_now() |> DateTime.truncate(:second)

    has_datetime = (date && date != "") or (time && time != "")
    title = if has_datetime, do: "Pick-up scheduled!", else: "Pick-up info shared"
    date_line = if date && date != "", do: "Date: #{date}\n", else: ""
    time_line = if time && time != "", do: "Time: #{time}\n", else: ""

    instruction_line =
      if instructions && instructions != "",
        do: "\n\nSpecial instructions: #{instructions}",
        else: ""

    body = """
    #{title}

    #{date_line}#{time_line}Address: #{address}#{instruction_line}

    To complete the purchase, use this link once you have your item in hand:
    #{completion_url}

    ⚠️ Only click the link when you have received your item and are ready to complete the transaction.
    """

    changeset =
      Order.changeset(order, %{
        pickup_date: if(date == "", do: nil, else: date),
        pickup_time: if(time == "", do: nil, else: time),
        pickup_address: address,
        pickup_instructions: if(instructions == "", do: nil, else: instructions),
        pickup_scheduled_at: now
      })

    with {:ok, scheduled} <- Repo.update(changeset),
         {:ok, event} <-
           insert_order_event(scheduled, %{
             actor_type: :vendor,
             to_status: "confirmed",
             body: String.trim(body)
           }) do
      {:ok, %{order: scheduled, event: event}}
    end
  end

  defp do_schedule_pickup(%Order{}, _details), do: {:error, :wrong_state}

  @doc """
  Cancels a previously scheduled pick-up, clearing the pickup details and
  returning the order to :confirmed state (status unchanged). Posts a
  status_change event so both parties are notified.
  The order's buyer or vendor can do this; {:error, :unauthorized} for
  anyone else (admins included, for now). {:error, :wrong_state} if the
  order is no longer :confirmed or has no pick-up scheduled.
  """
  def cancel_pickup(scope, %Order{} = order) do
    with {:ok, %{order: changed}} <-
           with_locked_order(scope, order.id, [:buyer, :vendor], fn locked, role ->
             do_cancel_pickup(locked, role)
           end) do
      {:ok, changed}
    end
  end

  defp do_cancel_pickup(
         %Order{status: :confirmed, pickup_scheduled_at: scheduled_at} = order,
         role
       )
       when not is_nil(scheduled_at) do
    body =
      if role == :buyer,
        do: "Buyer requested a new pick-up time. Please agree on a new time and reschedule.",
        else: "Vendor cancelled the pick-up. Please agree on a new time."

    changeset =
      Order.changeset(order, %{
        pickup_date: nil,
        pickup_time: nil,
        pickup_address: nil,
        pickup_instructions: nil,
        pickup_scheduled_at: nil
      })

    with {:ok, changed} <- Repo.update(changeset),
         {:ok, event} <-
           insert_order_event(changed, %{
             actor_type: event_actor_type(role),
             to_status: "confirmed",
             body: body
           }) do
      {:ok, %{order: changed, event: event}}
    end
  end

  defp do_cancel_pickup(%Order{}, _role), do: {:error, :wrong_state}

  @doc """
  Returns true if the conversation already has an open order (:requested or
  :confirmed) that contains the given product. Used to detect duplicate requests.
  """
  def has_open_order_for_product?(conversation_id, product_id) do
    Repo.exists?(
      from o in Order,
        join: i in OrderItem,
        on: i.order_id == o.id,
        where: o.conversation_id == ^conversation_id,
        where: o.status in [:requested, :confirmed],
        where: i.product_id == ^product_id
    )
  end

  @doc "Returns the single most-recent open order for a conversation, or nil. Used when adding items."
  def get_open_order_for_conversation(conversation_id) do
    Order
    |> where([o], o.conversation_id == ^conversation_id)
    |> where([o], o.status in [:requested, :confirmed])
    |> order_by([o], desc: o.inserted_at, desc: o.id)
    |> limit(1)
    |> preload(:items)
    |> Repo.one()
  end

  @doc "Returns open (:requested or :confirmed) orders for a conversation, newest first, with items preloaded."
  def list_open_orders_for_conversation(conversation_id) do
    Order
    |> where([o], o.conversation_id == ^conversation_id)
    |> where([o], o.status in [:requested, :confirmed])
    |> order_by([o], desc: o.inserted_at, desc: o.id)
    |> preload(items: [product: :product_images])
    |> Repo.all()
  end

  @doc """
  Returns the order with this id only if it belongs to this conversation
  and is still open (:requested or :confirmed), with the same preloads
  as get_order!/1. Returns nil otherwise.

  The conversation page uses this for every order button: the order id
  comes from the browser, so it must not be able to name an order of
  some other conversation.
  """
  def get_open_order_in_conversation(conversation_id, order_id) do
    Order
    |> where([o], o.id == ^order_id)
    |> where([o], o.conversation_id == ^conversation_id)
    |> where([o], o.status in [:requested, :confirmed])
    |> preload([:buyer, :artist, items: [product: :product_images]])
    |> Repo.one()
  end

  @doc "Fetches a single order by id with items, buyer, and artist preloaded. Raises if not found."
  def get_order!(id) do
    Order
    |> Repo.get!(id)
    |> Repo.preload([:buyer, :artist, items: [product: :product_images]])
  end

  @doc "Returns all orders for a buyer, sorted newest first."
  def list_orders_for_buyer(user_id) do
    Order
    |> where([o], o.buyer_id == ^user_id)
    |> order_by([o], desc: o.inserted_at, desc: o.id)
    |> preload([:items])
    |> Repo.all()
  end

  @doc """
  Returns all orders for an artist (vendor), sorted newest first, with
  items and the buyer preloaded (vendor pages show the buyer's username,
  never their email).
  """
  def list_orders_for_artist(artist_id) do
    Order
    |> where([o], o.artist_id == ^artist_id)
    |> order_by([o], desc: o.inserted_at, desc: o.id)
    |> preload([:items, :buyer])
    |> Repo.all()
  end

  @doc """
  The artist's `count` newest orders, with the same preloads as
  `list_orders_for_artist/1`. For the dashboard, which shows only a
  few: the limit is applied in the database, before anything is
  loaded.
  """
  def list_recent_orders_for_artist(artist_id, count) do
    Order
    |> where([o], o.artist_id == ^artist_id)
    |> order_by([o], desc: o.inserted_at, desc: o.id)
    |> limit(^count)
    |> preload([:items, :buyer])
    |> Repo.all()
  end

  @doc """
  True if the artist has at least one order (in any status) from this
  buyer. Part of Reviews.may_report_buyer?/2.
  """
  def artist_has_order_from_buyer?(artist_id, buyer_id) do
    Order
    |> where([o], o.artist_id == ^artist_id and o.buyer_id == ^buyer_id)
    |> Repo.exists?()
  end

  # Converts an OrderItem to a price-explicit amendment spec, preserving the
  # snapshot unit_price so price changes on the product don't affect open orders.
  defp to_spec(%OrderItem{} = item) do
    %{
      product_id: item.product_id,
      product_title: item.product_title,
      quantity: item.quantity,
      unit_price: item.unit_price
    }
  end

  # Same as to_spec/1, but for a whole item list.
  defp to_specs(items), do: Enum.map(items, &to_spec/1)

  # Subtotal + a flat 5% platform fee (rounded to the cent) + total, from a
  # list of %{unit_price, quantity} specs. Shared by create_order and every
  # do_amend-based mutation so the fee is calculated the same way everywhere.
  defp calculate_totals_from_specs(specs) do
    subtotal =
      Enum.reduce(specs, Decimal.new(0), fn %{unit_price: price, quantity: q}, acc ->
        Decimal.add(acc, Decimal.mult(price, Decimal.new(q)))
      end)

    platform_fee = Decimal.mult(subtotal, Decimal.new("0.05")) |> Decimal.round(2)
    total = Decimal.add(subtotal, platform_fee)
    {subtotal, platform_fee, total}
  end

  # Used by create_order only (new items always use current product price).
  defp calculate_totals(items) do
    specs =
      Enum.map(items, fn %{product: p, quantity: q} ->
        %{unit_price: p.price, quantity: q}
      end)

    calculate_totals_from_specs(specs)
  end

  # Internal workhorse for all amendment paths. Runs inside
  # with_locked_order/4's transaction: `order` is the locked order, and
  # the specs were worked out from its items as they are now.
  # specs is a list of %{product_id, product_title, quantity, unit_price}.
  #
  # Deliberately does NOT reset status or clear complete_token/pickup details.
  # Item changes commonly happen in person (buyer adds one more piece while
  # already at the vendor's door for a scheduled pickup) — forcing a fresh
  # vendor re-confirmation and a brand new completion link for that case would
  # be pure friction. The safeguard that matters is buyer-facing: the buyer
  # must see the updated quantity/total before they complete the purchase.
  # The completion page shows the order as it was when it opened, so
  # complete_pickup/3 takes the order the buyer saw there and refuses if
  # its items or total have changed since (audit C-7).
  # role is who made the change (:buyer, :vendor or :admin), for the event.
  defp do_amend(%Order{} = order, specs, role, event_body) do
    {subtotal, platform_fee, total} = calculate_totals_from_specs(specs)

    changeset =
      Order.changeset(order, %{
        subtotal: subtotal,
        platform_fee: platform_fee,
        total: total
      })

    with {:ok, amended} <- Repo.update(changeset),
         {_count, _} = Repo.delete_all(from(i in OrderItem, where: i.order_id == ^order.id)),
         {:ok, items} <- insert_order_items(order.id, specs),
         {:ok, event} <-
           insert_order_event(amended, %{
             actor_type: event_actor_type(role),
             from_status: to_string(order.status),
             to_status: to_string(amended.status),
             body: event_body
           }) do
      # The new item rows, not the ones loaded before the change.
      {:ok, %{order: %{amended | items: items}, event: event}}
    end
  end

  # Inserts one order item per spec. Returns {:ok, items}, or the first
  # {:error, changeset} (the surrounding transaction then undoes the rest).
  defp insert_order_items(order_id, specs) do
    Enum.reduce_while(specs, {:ok, []}, fn spec, {:ok, inserted} ->
      changeset =
        OrderItem.changeset(%OrderItem{}, %{
          order_id: order_id,
          product_id: spec.product_id,
          quantity: spec.quantity,
          unit_price: spec.unit_price,
          product_title: spec.product_title,
          return_policy_snapshot: "All sales final unless item is significantly not as described."
        })

      case Repo.insert(changeset) do
        {:ok, item} -> {:cont, {:ok, inserted ++ [item]}}
        {:error, changeset} -> {:halt, {:error, changeset}}
      end
    end)
  end
end
