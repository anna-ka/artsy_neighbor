defmodule ArtsyNeighbor.ArtistsTest do
  use ArtsyNeighbor.DataCase

  alias ArtsyNeighbor.Accounts
  alias ArtsyNeighbor.Admin.AdminArtists
  alias ArtsyNeighbor.Artists
  alias ArtsyNeighbor.Artists.Artist
  alias ArtsyNeighbor.Artists.ArtistImage
  alias ArtsyNeighbor.Products
  alias ArtsyNeighbor.Orders.Order
  alias ArtsyNeighbor.Orders.OrderItem
  alias ArtsyNeighbor.Conversations.Conversation
  alias ArtsyNeighbor.Conversations.ConversationEvent
  alias ArtsyNeighbor.Reviews
  alias ArtsyNeighbor.Reviews.VendorReview
  alias ArtsyNeighbor.Reviews.BuyerReview
  alias ArtsyNeighbor.Reviews.ProductReview
  alias ArtsyNeighbor.Reviews.Flag
  alias ArtsyNeighbor.Repo

  import ArtsyNeighbor.ArtistsFixtures
  import ArtsyNeighbor.AccountsFixtures
  import ArtsyNeighbor.ProductsFixtures
  import ArtsyNeighbor.OrdersFixtures
  import ArtsyNeighbor.ReviewsFixtures

  # ---------------------------------------------------------------------------
  # These attrs satisfy activation_changeset (the full-profile changeset).
  # user_id is intentionally omitted here because assoc_constraint only fires
  # at the database level — it does NOT make a changeset invalid on its own.
  # Tests that need a real persisted artist use artist_fixture() instead.
  # ---------------------------------------------------------------------------
  @valid_attrs %{
    nickname: "VanGogh",
    first_name: "Vincent",
    last_name: "Artist",
    phone: "416-555-1234",
    bio:
      "This is a valid bio for testing purposes. It is written to be at least 75 characters long.",
    email: "vincent@example.com",
    street_address: "123 Test Street",
    area_code: "M5H 2N2",
    medium: ["Oil painting"]
  }

  # ---------------------------------------------------------------------------
  # list_artists/0 — public-facing function, should only return active artists
  # ---------------------------------------------------------------------------
  describe "list_artists/0" do
    # The fixture defaults to status: :active so this basic case still holds.
    test "returns active artists" do
      artist = artist_fixture(%{status: :active})
      result = Artists.list_artists()
      assert length(result) == 1
      assert hd(result).id == artist.id
    end

    test "returns empty list when no artists exist" do
      assert Artists.list_artists() == []
    end

    # Inactive artists are real vendors who have temporarily turned off their
    # profile. They should not appear on public pages.
    test "excludes inactive artists" do
      artist_fixture(%{status: :inactive})
      assert Artists.list_artists() == []
    end

    # Removed artists are soft-deleted. Their record stays in the DB but they
    # must never surface to the public under any circumstances.
    test "excludes removed artists" do
      artist_fixture(%{status: :removed})
      assert Artists.list_artists() == []
    end
  end

  # ---------------------------------------------------------------------------
  # list_artists_all_status/0 — admin-only function, returns every artist
  # regardless of status, sorted active → inactive → removed, then by nickname
  # ---------------------------------------------------------------------------
  describe "list_artists_all_status/0" do
    test "returns artists of all statuses" do
      _active = artist_fixture(%{status: :active})
      _inactive = artist_fixture(%{status: :inactive})
      _removed = artist_fixture(%{status: :removed})
      result = Artists.list_artists_all_status()
      assert length(result) == 3
    end

    test "sorts active first, then inactive, then removed" do
      # Create out of alphabetical/insertion order to be sure sort is by status, not insertion
      removed = artist_fixture(%{status: :removed, nickname: "Zara"})
      inactive = artist_fixture(%{status: :inactive, nickname: "Marco"})
      active = artist_fixture(%{status: :active, nickname: "Elena"})

      ids = Artists.list_artists_all_status() |> Enum.map(& &1.id)
      assert ids == [active.id, inactive.id, removed.id]
    end

    test "within the same status, sorts alphabetically by nickname" do
      b_artist = artist_fixture(%{status: :active, nickname: "Berta"})
      a_artist = artist_fixture(%{status: :active, nickname: "Anna"})

      [first, second] = Artists.list_artists_all_status()
      assert first.id == a_artist.id
      assert second.id == b_artist.id
    end

    test "preloads artist_images for each artist" do
      artist = artist_fixture()
      {:ok, _} = Artists.create_artist_image(artist, %{path: "/uploads/test.jpg", position: 1})

      [result] = Artists.list_artists_all_status()
      # If images were not preloaded, this would be an Ecto.Association.NotLoaded struct
      assert is_list(result.artist_images)
      assert length(result.artist_images) == 1
    end
  end

  # ---------------------------------------------------------------------------
  # soft_delete_artist/1 — soft-delete an artist and set their products
  # :archived
  # ---------------------------------------------------------------------------
  describe "soft_delete_artist/1" do
    test "sets the artist's status to :removed" do
      artist = artist_fixture()
      assert {:ok, updated} = Artists.soft_delete_artist(artist)
      assert updated.status == :removed
    end

    # When an artist is removed, their products should stop being visible on
    # public pages. We set status to :archived rather than deleting them,
    # because products may be referenced by existing orders — the whole
    # catalog goes into the same bucket a vendor's own individual archive
    # action uses, unconditionally (even a product that was merely
    # :unavailable, not previously archived, ends up :archived here).
    test "sets all of the artist's products to :archived" do
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})

      # Confirm the product starts :available
      assert Products.get_product!(product.id).status == :available

      {:ok, _} = Artists.soft_delete_artist(artist)
      assert Products.get_product!(product.id).status == :archived
    end

    test "returns the updated artist with artist_images preloaded" do
      artist = artist_fixture()
      {:ok, updated} = Artists.soft_delete_artist(artist)

      # Must have artist_images loaded so the admin index can stream_insert without crashing
      assert is_list(updated.artist_images)
      assert updated.status == :removed
    end

    test "does not affect products belonging to other artists" do
      artist_a = artist_fixture()
      artist_b = artist_fixture()
      product_b = product_fixture(%{artist_id: artist_b.id})

      {:ok, _} = Artists.soft_delete_artist(artist_a)

      # artist_b's product should be untouched
      assert Products.get_product!(product_b.id).status == :available
    end
  end

  # ---------------------------------------------------------------------------
  # restore_artist/1 — reverses soft_delete_artist/1
  # ---------------------------------------------------------------------------
  describe "restore_artist/1" do
    test "sets a removed artist's status to :inactive, not :active" do
      artist = artist_fixture()
      {:ok, removed} = Artists.soft_delete_artist(artist)

      assert {:ok, restored} = Artists.restore_artist(removed)
      assert restored.status == :inactive
    end

    test "does not touch the artist's products" do
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})
      {:ok, removed} = Artists.soft_delete_artist(artist)

      assert Products.get_product!(product.id).status == :archived

      {:ok, _} = Artists.restore_artist(removed)

      # Products stay :archived — the vendor re-lists them individually,
      # restoring the profile doesn't silently re-list their whole catalog.
      assert Products.get_product!(product.id).status == :archived
    end

    # Guards against a stale page / double-click / race silently demoting a
    # live artist instead of being a meaningful restore.
    test "refuses to restore an already-:active artist" do
      artist = artist_fixture(%{status: :active})

      assert {:error, :already_active} = Artists.restore_artist(artist)
      assert Artists.get_artist(artist.id).status == :active
    end

    test "succeeds on an :inactive artist (idempotent, still lands on :inactive)" do
      artist = artist_fixture(%{status: :inactive})

      assert {:ok, restored} = Artists.restore_artist(artist)
      assert restored.status == :inactive
    end

    # Defensive guard, not a live scenario: nothing in the app can
    # currently delete a User (Accounts has no delete_user/1). Simulates it
    # directly at the DB level — artists.user_id is on_delete: :nilify_all,
    # so deleting the user nilifies the artist's user_id rather than
    # leaving a dangling reference.
    test "refuses to restore an artist whose linked user account no longer exists" do
      artist = artist_fixture()
      {:ok, removed} = Artists.soft_delete_artist(artist)

      Repo.delete!(Accounts.get_user!(artist.user_id))

      artist_with_nil_user = Artists.get_artist!(removed.id)
      assert artist_with_nil_user.user_id == nil

      assert {:error, :user_missing} = Artists.restore_artist(artist_with_nil_user)
    end
  end

  # ---------------------------------------------------------------------------
  # deactivate_artist/1 — vendor self-service pause (:active -> :inactive),
  # cascading :available products to :unavailable. Lighter than
  # soft_delete_artist/1: only touches currently-:available products, and
  # is meant to be reversible (via the vendor's own dashboard toggle back to
  # :active, even though the products themselves don't auto-restore).
  # ---------------------------------------------------------------------------
  describe "deactivate_artist/1" do
    test "sets the artist's status to :inactive" do
      artist = artist_fixture(%{status: :active})
      assert {:ok, updated} = Artists.deactivate_artist(artist)
      assert updated.status == :inactive
    end

    test "sets the artist's :available products to :unavailable" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})
      assert Products.get_product!(product.id).status == :available

      {:ok, _} = Artists.deactivate_artist(artist)

      assert Products.get_product!(product.id).status == :unavailable
    end

    # A pause shouldn't disturb a deliberate per-product choice the vendor
    # already made — contrast soft_delete_artist/1, which forces every
    # product to :archived unconditionally because it's a full removal.
    test "leaves an already-:archived product alone" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})
      {:ok, _} = Products.soft_delete_product(admin_scope_fixture(), product)
      assert Products.get_product!(product.id).status == :archived

      {:ok, _} = Artists.deactivate_artist(artist)

      assert Products.get_product!(product.id).status == :archived
    end

    test "does not affect products belonging to other artists" do
      artist_a = artist_fixture(%{status: :active})
      artist_b = artist_fixture(%{status: :active})
      product_b = product_fixture(%{artist_id: artist_b.id})

      {:ok, _} = Artists.deactivate_artist(artist_a)

      assert Products.get_product!(product_b.id).status == :available
    end

    test "refuses on an artist that isn't currently :active" do
      artist = artist_fixture(%{status: :inactive})
      assert {:error, :not_active} = Artists.deactivate_artist(artist)
    end

    test "refuses on a :removed artist rather than silently resurrecting them to :inactive" do
      artist = artist_fixture(%{status: :active})
      {:ok, removed} = Artists.soft_delete_artist(artist)

      assert {:error, :not_active} = Artists.deactivate_artist(removed)
      assert Artists.get_artist(artist.id).status == :removed
    end
  end

  # ---------------------------------------------------------------------------
  # change_status/2 — the one entry point for a form that offers a status
  # choice (the admin artist form's dropdown). It goes through the
  # dedicated function for each change, so the cascades and checks hold
  # whichever way a status is changed.
  # ---------------------------------------------------------------------------
  describe "change_status/2" do
    test ":active -> :inactive cascades :available products to :unavailable" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})

      assert {:ok, updated} = Artists.change_status(artist, :inactive)
      assert updated.status == :inactive
      assert Products.get_product!(product.id).status == :unavailable
    end

    test "leaves an already-:archived product alone on that same transition" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})
      {:ok, _} = Products.soft_delete_product(admin_scope_fixture(), product)

      {:ok, _} = Artists.change_status(artist, :inactive)

      assert Products.get_product!(product.id).status == :archived
    end

    test "accepts the status as a string, as a form sends it" do
      artist = artist_fixture(%{status: :active})

      assert {:ok, %Artist{status: :inactive}} = Artists.change_status(artist, "inactive")
    end

    test "refuses a status that doesn't exist" do
      artist = artist_fixture(%{status: :active})

      assert {:error, :invalid_status} = Artists.change_status(artist, "deleted")
      assert Artists.get_artist!(artist.id).status == :active
    end

    test "the same status is a no-op" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})

      assert {:ok, %Artist{status: :active}} = Artists.change_status(artist, :active)
      assert Products.get_product!(product.id).status == :available
    end

    test ":inactive -> :active needs a profile photo, and leaves products alone" do
      artist = artist_fixture(%{status: :inactive})
      product = product_fixture(%{artist_id: artist.id})

      assert {:error, changeset} = Artists.change_status(artist, :active)
      assert Artists.needs_profile_photo_message() in errors_on(changeset).status

      artist_image_fixture(artist)
      assert {:ok, %Artist{status: :active}} = Artists.change_status(artist, :active)
      assert Products.get_product!(product.id).status == :available
    end

    test "-> :removed archives all their products, like soft_delete_artist/1" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})

      assert {:ok, %Artist{status: :removed}} = Artists.change_status(artist, :removed)
      assert Products.get_product!(product.id).status == :archived
    end
  end

  # ---------------------------------------------------------------------------
  # The general profile update never changes the status: the profile
  # changeset doesn't take one. Otherwise a hand-made request from the
  # vendor's profile form could set any status, skipping the rules.
  # ---------------------------------------------------------------------------
  describe "update_artist/2 ignores a status" do
    test "a status among the attrs is ignored, other fields are saved" do
      artist = artist_fixture(%{status: :active})
      product = product_fixture(%{artist_id: artist.id})

      assert {:ok, updated} =
               Artists.update_artist(artist, %{status: :removed, bio: String.duplicate("x", 100)})

      assert updated.status == :active
      assert updated.bio == String.duplicate("x", 100)
      assert Products.get_product!(product.id).status == :available
    end

    test "a new profile is always :inactive, whatever status is sent" do
      user = ArtsyNeighbor.AccountsFixtures.user_fixture()

      assert {:ok, artist} =
               AdminArtists.create_artist(%{
                 nickname: "eager-artist",
                 first_name: "Eager",
                 last_name: "Artist",
                 phone: "416-555-1234",
                 bio: String.duplicate("b", 80),
                 email: "eager@example.com",
                 street_address: "1 Test Street",
                 area_code: "V8W 1A1",
                 medium: ["Oil painting"],
                 status: :active,
                 user_id: user.id
               })

      assert artist.status == :inactive
    end
  end

  # ---------------------------------------------------------------------------
  # Regression coverage: a :removed artist's own account could once reach
  # /vendor (since 2026-12-02 the guards send it to /vendor/removed), and
  # used to be able to self-resurrect straight to :active via the
  # dashboard's "activate profile" toggle, or via the admin edit form's
  # status dropdown. The refusal lives in Artist.status_changeset/2, the
  # only changeset that takes a status, so every entry point gets it.
  # ---------------------------------------------------------------------------
  describe "refuses :removed -> :active in one step" do
    test "change_status/2 refuses, returning an invalid changeset with a status error" do
      artist = artist_fixture(%{status: :active})
      artist_image_fixture(artist)
      {:ok, removed} = Artists.soft_delete_artist(artist)

      assert {:error, changeset} = Artists.change_status(removed, :active)
      refute changeset.valid?

      assert "cannot go directly from removed to active — restore the artist first (sets status to inactive), then activate separately" in errors_on(
               changeset
             ).status

      assert Artists.get_artist!(artist.id).status == :removed
    end

    # Through the admin form only, since 2026-12-02: the artist's own
    # update_artist/2 is refused (see "a removed profile can't be changed").
    test "other fields can still be edited on a :removed artist by the admin form" do
      artist = artist_fixture(%{status: :active})
      {:ok, removed} = Artists.soft_delete_artist(artist)

      assert {:ok, updated} =
               AdminArtists.update_artist(removed, %{bio: String.duplicate("y", 100)})

      assert updated.status == :removed
    end

    test "still allows :removed -> :inactive (through restore_artist/1)" do
      artist = artist_fixture(%{status: :active})
      {:ok, removed} = Artists.soft_delete_artist(artist)

      assert {:ok, updated} = Artists.change_status(removed, :inactive)
      assert updated.status == :inactive
    end

    test "still allows :inactive -> :active (the legitimate second step, after restore)" do
      artist = artist_fixture(%{status: :inactive})
      artist_image_fixture(artist)

      assert {:ok, updated} = Artists.change_status(artist, :active)
      assert updated.status == :active
    end
  end

  describe "Artist.status_changeset/2 — same :removed -> :active refusal, belt-and-suspenders" do
    test "refuses even though none of status_changeset/2's own callers currently attempt this" do
      artist = artist_fixture(%{status: :removed})

      changeset = Artist.status_changeset(artist, %{status: :active})
      refute changeset.valid?

      assert "cannot go directly from removed to active — restore the artist first (sets status to inactive), then activate separately" in errors_on(
               changeset
             ).status
    end
  end

  # ---------------------------------------------------------------------------
  # hard_delete_artist/1 — hard delete for admin/testing cleanup. Unlike
  # soft_delete_artist/1, this permanently removes the artist row plus every
  # dependent row across orders, order_items, conversations,
  # conversation_events, and the three review tables — all of which reference
  # artist/order/product with on_delete: :nothing or :restrict at the DB
  # level, so the context has to clear them in dependency order itself.
  # ---------------------------------------------------------------------------
  describe "hard_delete_artist/1" do
    test "removes the artist row entirely" do
      artist = artist_fixture()
      assert {:ok, _} = Artists.hard_delete_artist(artist)
      assert Artists.get_artist(artist.id) == nil
    end

    # The row-lock step used to be repo.one!/1, which raised
    # Ecto.NoResultsError on an already-deleted artist; the shared HardDelete
    # helper returns an error tuple instead.
    test "returns {:error, :not_found} if the artist is already gone" do
      artist = artist_fixture()
      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Artists.hard_delete_artist(artist) == {:error, :not_found}
    end

    test "deletes the artist's products" do
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})

      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Repo.get(Products.Product, product.id) == nil
    end

    test "cascades through a full order: order, order item, conversation, conversation event, and all three review types" do
      buyer = user_fixture()
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})

      order = order_fixture(%{buyer_id: buyer.id, artist_id: artist.id})

      {:ok, item} =
        %OrderItem{}
        |> OrderItem.changeset(%{
          order_id: order.id,
          product_id: product.id,
          quantity: 1,
          unit_price: "50.00",
          product_title: product.title
        })
        |> Repo.insert()

      {:ok, event} =
        %ConversationEvent{event_type: :message}
        |> ConversationEvent.message_changeset(%{
          actor_type: :buyer,
          body: "hi",
          conversation_id: order.conversation_id,
          actor_id: buyer.id
        })
        |> Repo.insert()

      vendor_review =
        vendor_review_fixture(%{order_id: order.id, artist_id: artist.id, reviewer_id: buyer.id})

      buyer_review =
        buyer_review_fixture(%{
          order_id: order.id,
          buyer_id: buyer.id,
          reviewer_id: artist.user_id
        })

      product_review =
        product_review_fixture(%{
          order_id: order.id,
          product_id: product.id,
          reviewer_id: buyer.id
        })

      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Repo.get(Order, order.id) == nil
      assert Repo.get(OrderItem, item.id) == nil
      assert Repo.get(Conversation, order.conversation_id) == nil
      assert Repo.get(ConversationEvent, event.id) == nil
      assert Repo.get(VendorReview, vendor_review.id) == nil
      assert Repo.get(BuyerReview, buyer_review.id) == nil
      assert Repo.get(ProductReview, product_review.id) == nil
    end

    test "does not affect another artist's products, orders, or conversations" do
      buyer = user_fixture()
      artist_a = artist_fixture()
      artist_b = artist_fixture()
      product_b = product_fixture(%{artist_id: artist_b.id})
      order_b = order_fixture(%{buyer_id: buyer.id, artist_id: artist_b.id})

      {:ok, _} = Artists.hard_delete_artist(artist_a)

      assert Repo.get(Products.Product, product_b.id) != nil
      assert Repo.get(Order, order_b.id) != nil
      assert Artists.get_artist(artist_b.id) != nil
    end

    # Flag.subject_id is a polymorphic reference (no real DB-level FK — it
    # can point at an artist or at any of three review tables depending on
    # subject_type), so hard_delete_artist/1 has to clean these up by hand rather
    # than relying on a cascade. These tests exist specifically to catch a
    # regression there.
    test "deletes flags reporting the artist directly" do
      reporter = user_fixture()
      artist = artist_fixture()

      {:ok, flag} =
        Reviews.create_flag(%{
          subject_type: "vendor",
          subject_id: artist.id,
          reason: "This vendor never showed up for the scheduled pickup.",
          reporter_id: reporter.id
        })

      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Repo.get(Flag, flag.id) == nil
    end

    test "deletes flags reporting a vendor, buyer, or product review tied to the artist" do
      buyer = user_fixture()
      reporter = user_fixture()
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})
      order = order_fixture(%{buyer_id: buyer.id, artist_id: artist.id})

      vendor_review =
        vendor_review_fixture(%{order_id: order.id, artist_id: artist.id, reviewer_id: buyer.id})

      buyer_review =
        buyer_review_fixture(%{
          order_id: order.id,
          buyer_id: buyer.id,
          reviewer_id: artist.user_id
        })

      product_review =
        product_review_fixture(%{
          order_id: order.id,
          product_id: product.id,
          reviewer_id: buyer.id
        })

      {:ok, vendor_review_flag} =
        Reviews.create_flag(%{
          subject_type: "vendor_review_of",
          subject_id: vendor_review.id,
          reason: "This review looks fake and possibly defamatory.",
          reporter_id: reporter.id
        })

      {:ok, buyer_review_flag} =
        Reviews.create_flag(%{
          subject_type: "buyer_review_of",
          subject_id: buyer_review.id,
          reason: "This review looks fake and possibly defamatory.",
          reporter_id: reporter.id
        })

      {:ok, product_review_flag} =
        Reviews.create_flag(%{
          subject_type: "product_review_of",
          subject_id: product_review.id,
          reason: "This review looks fake and possibly defamatory.",
          reporter_id: reporter.id
        })

      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Repo.get(Flag, vendor_review_flag.id) == nil
      assert Repo.get(Flag, buyer_review_flag.id) == nil
      assert Repo.get(Flag, product_review_flag.id) == nil
    end

    test "deletes a flag reporting a product belonging to the artist directly" do
      reporter = user_fixture()
      artist = artist_fixture()
      product = product_fixture(%{artist_id: artist.id})

      {:ok, product_flag} =
        Reviews.create_flag(%{
          subject_type: "product",
          subject_id: product.id,
          reason: "This listing appears to be selling something illegal.",
          reporter_id: reporter.id
        })

      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Repo.get(Flag, product_flag.id) == nil
    end

    test "does not delete a product flag belonging to another artist" do
      reporter = user_fixture()
      artist_a = artist_fixture()
      artist_b = artist_fixture()
      product_b = product_fixture(%{artist_id: artist_b.id})

      {:ok, unrelated_product_flag} =
        Reviews.create_flag(%{
          subject_type: "product",
          subject_id: product_b.id,
          reason: "Unrelated flag against a different artist's product.",
          reporter_id: reporter.id
        })

      {:ok, _} = Artists.hard_delete_artist(artist_a)

      assert Repo.get(Flag, unrelated_product_flag.id) != nil
    end

    test "does not delete a flag belonging to another artist" do
      reporter = user_fixture()
      artist_a = artist_fixture()
      artist_b = artist_fixture()

      {:ok, unrelated_flag} =
        Reviews.create_flag(%{
          subject_type: "vendor",
          subject_id: artist_b.id,
          reason: "Unrelated flag against a different vendor entirely.",
          reporter_id: reporter.id
        })

      {:ok, _} = Artists.hard_delete_artist(artist_a)

      assert Repo.get(Flag, unrelated_flag.id) != nil
    end
  end

  # ---------------------------------------------------------------------------
  # save_onboarding_progress/2
  #
  # This is the onboarding-specific save path. The changeset it receives comes
  # from registration_changeset (step 1 validation only — no bio or medium
  # required). Two branches:
  #   - artist has no id → inserts into DB + creates default collection (Multi)
  #   - artist already has an id → plain update
  # ---------------------------------------------------------------------------
  describe "save_onboarding_progress/2" do
    # The new-artist path goes through create_artist/1 which runs a Multi
    # transaction: insert artist + insert "Uncategorized" collection.
    test "inserts a new artist and creates the default collection when artist has no id" do
      user = user_fixture()

      changeset =
        Artists.registration_change_artist(%Artist{user_id: user.id}, %{
          nickname: "Newbie",
          first_name: "Test",
          last_name: "Artist",
          phone: "416-555-1234",
          email: "newbie@example.com",
          street_address: "100 Test St",
          area_code: "M5H 2N2"
        })

      assert {:ok, artist} = Artists.save_onboarding_progress(changeset, 1)

      collections = Products.list_collections_for_artist(artist.id)
      assert length(collections) == 1
      assert hd(collections).name == "Uncategorized"
    end

    test "stamps the given step value onto the artist" do
      user = user_fixture()

      changeset =
        Artists.registration_change_artist(%Artist{user_id: user.id}, %{
          nickname: "Steppy",
          first_name: "Test",
          last_name: "Artist",
          phone: "416-555-1234",
          email: "steppy@example.com",
          street_address: "100 Test St",
          area_code: "M5H 2N2"
        })

      assert {:ok, artist} = Artists.save_onboarding_progress(changeset, 1)
      assert artist.onboarding_step == 1
    end

    # The update path (artist already exists) just does a Repo.update.
    # It does not recreate the collection.
    test "updates an existing artist's onboarding_step without re-creating the collection" do
      artist = artist_fixture()
      changeset = Artists.registration_change_artist(artist, %{nickname: artist.nickname})

      assert {:ok, updated} = Artists.save_onboarding_progress(changeset, 2)
      assert updated.onboarding_step == 2

      # Collection count should remain exactly 1 (created when artist was first inserted)
      assert length(Products.list_collections_for_artist(artist.id)) == 1
    end

    test "returns an error changeset when the changeset is invalid" do
      # Pass an invalid changeset (nickname required but blank)
      changeset = Artists.registration_change_artist(%Artist{}, %{nickname: ""})

      assert {:error, %Ecto.Changeset{}} = Artists.save_onboarding_progress(changeset, 1)
    end
  end

  # ---------------------------------------------------------------------------
  # Onboarding flow — registration_changeset (step 1)
  #
  # This is the lightweight first-step changeset. It only validates the basics
  # needed to create an account: name, email, phone, address. Bio and medium
  # are intentionally NOT required here — the vendor fills those in later.
  # ---------------------------------------------------------------------------
  describe "onboarding flow — registration_changeset (step 1)" do
    test "succeeds with only step-1 fields — bio and medium are not required" do
      user = user_fixture()

      changeset =
        Artists.registration_change_artist(%Artist{user_id: user.id}, %{
          nickname: "EarlyBird",
          first_name: "Test",
          last_name: "Artist",
          phone: "416-555-1234",
          email: "early@example.com",
          street_address: "100 Test St",
          area_code: "M5H 2N2"
        })

      assert changeset.valid?
    end

    # Each field below IS required at step 1
    test "requires nickname" do
      changeset = Artists.registration_change_artist(%Artist{}, %{nickname: nil})
      assert "can't be blank" in errors_on(changeset).nickname
    end

    test "requires email" do
      changeset = Artists.registration_change_artist(%Artist{}, %{email: nil})
      assert "can't be blank" in errors_on(changeset).email
    end

    test "requires phone" do
      changeset = Artists.registration_change_artist(%Artist{}, %{phone: nil})
      assert "can't be blank" in errors_on(changeset).phone
    end

    test "requires street_address" do
      changeset = Artists.registration_change_artist(%Artist{}, %{street_address: nil})
      assert "can't be blank" in errors_on(changeset).street_address
    end

    # These fields are NOT required at registration — no error expected
    test "allows bio to be nil (not collected until step 2)" do
      changeset = Artists.registration_change_artist(%Artist{}, %{bio: nil})
      assert Map.get(errors_on(changeset), :bio, []) == []
    end

    test "allows medium to be nil (not collected until step 2)" do
      changeset = Artists.registration_change_artist(%Artist{}, %{medium: nil})
      assert Map.get(errors_on(changeset), :medium, []) == []
    end
  end

  # ---------------------------------------------------------------------------
  # Onboarding flow — activation_changeset (full profile)
  #
  # This is the strict changeset used for the final profile save. All required
  # fields must be present. If a vendor tries to bypass step 2 (bio, medium)
  # and jump straight to the final save, activation_changeset will reject it.
  # ---------------------------------------------------------------------------
  describe "onboarding flow — activation_changeset (full profile)" do
    test "succeeds when all required fields are present" do
      changeset = Artist.activation_changeset(%Artist{}, @valid_attrs)
      # Note: valid? is true even without user_id because assoc_constraint only
      # fires at the DB level (FK violation), not at changeset-build time.
      assert changeset.valid?
    end

    # If an artist somehow calls the final save without having filled in step 2,
    # activation_changeset must reject it — bio is required for the full profile.
    test "fails when bio is missing — cannot activate without completing step 2" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :bio, nil))
      assert "can't be blank" in errors_on(changeset).bio
    end

    # Same for medium — without a medium the public profile would be empty.
    test "fails when medium is missing — cannot activate without completing step 2" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :medium, nil))
      assert "can't be blank" in errors_on(changeset).medium
    end

    # A bio that is too short fails even if it is present — we require substance.
    test "fails when bio is too short (under 75 characters)" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :bio, "Too short."))

      assert errors_on(changeset).bio != []
    end

    # If an artist who completed step 1 (has nickname, email, etc. but no bio)
    # attempts activation, they should get a clear error, not a crash.
    test "fails when called on a step-1-only artist — bio and medium still required" do
      step1_attrs = %{
        nickname: "Incomplete",
        first_name: "Test",
        last_name: "Artist",
        phone: "416-555-1234",
        email: "incomplete@example.com",
        street_address: "100 Test St",
        area_code: "M5H 2N2"
        # bio and medium intentionally omitted — simulates step 1 → step 3 jump
      }

      changeset = Artist.activation_changeset(%Artist{}, step1_attrs)
      refute changeset.valid?
      assert errors_on(changeset).bio != []
      assert errors_on(changeset).medium != []
    end
  end

  # ---------------------------------------------------------------------------
  # Onboarding flow — onboarding_complete field
  #
  # This boolean is what distinguishes "profile being set up" from "profile
  # is live and can be edited freely." It defaults to false and is only set
  # to true by the server, at the last step's save (the vendor profile
  # form's save_artist/2).
  # ---------------------------------------------------------------------------
  describe "onboarding flow — onboarding_complete field" do
    test "defaults to false on a new artist" do
      changeset = Artist.activation_changeset(%Artist{}, @valid_attrs)
      assert Ecto.Changeset.get_field(changeset, :onboarding_complete) == false
    end
  end

  # ---------------------------------------------------------------------------
  # Fields only the server sets (audit S-2)
  #
  # The vendor profile form sends its fields straight to
  # activation_changeset/2 and registration_changeset/2, so a hand-made
  # request could send anything. Neither takes the owner (user_id) or the
  # onboarding state. Only admin_changeset/2 takes an owner: it's for the
  # admin form and test fixtures, both through AdminArtists. (Sample data
  # sets the owner on the struct instead.)
  # ---------------------------------------------------------------------------
  describe "fields only the server sets" do
    @server_only %{user_id: 12_345, onboarding_step: 3, onboarding_complete: true}

    test "activation_changeset ignores user_id, onboarding_step and onboarding_complete" do
      changeset = Artist.activation_changeset(%Artist{}, Map.merge(@valid_attrs, @server_only))

      assert Ecto.Changeset.get_change(changeset, :user_id) == nil
      assert Ecto.Changeset.get_change(changeset, :onboarding_step) == nil
      assert Ecto.Changeset.get_change(changeset, :onboarding_complete) == nil
    end

    test "registration_changeset ignores user_id, onboarding_step and onboarding_complete" do
      changeset =
        Artists.registration_change_artist(%Artist{}, Map.merge(@valid_attrs, @server_only))

      assert Ecto.Changeset.get_change(changeset, :user_id) == nil
      assert Ecto.Changeset.get_change(changeset, :onboarding_step) == nil
      assert Ecto.Changeset.get_change(changeset, :onboarding_complete) == nil
    end

    test "admin_changeset takes an owner, but not the onboarding state" do
      changeset = Artist.admin_changeset(%Artist{}, Map.merge(@valid_attrs, @server_only))

      assert Ecto.Changeset.get_change(changeset, :user_id) == 12_345
      assert Ecto.Changeset.get_change(changeset, :onboarding_step) == nil
      assert Ecto.Changeset.get_change(changeset, :onboarding_complete) == nil
    end

    test "AdminArtists.create_artist/1 refuses a second profile for the same user, with a form error" do
      existing = artist_fixture()

      attrs = Map.merge(@valid_attrs, %{user_id: existing.user_id, email: "second@example.com"})
      assert {:error, changeset} = AdminArtists.create_artist(attrs)
      assert "already has an artist profile" in errors_on(changeset).user_id
    end

    test "a second profile for the same user is refused on the onboarding path too" do
      existing = artist_fixture()

      changeset =
        Artists.registration_change_artist(%Artist{user_id: existing.user_id}, %{
          nickname: "Second",
          first_name: "Test",
          last_name: "Artist",
          phone: "416-555-1234",
          email: "second@example.com",
          street_address: "100 Test St",
          area_code: "M5H 2N2"
        })

      assert {:error, changeset} = Artists.save_onboarding_progress(changeset, 1)
      assert errors_on(changeset).user_id != []
    end
  end

  # ---------------------------------------------------------------------------
  # Basic read operations
  # ---------------------------------------------------------------------------
  describe "read operations" do
    test "list_artists/0 returns all active artists" do
      artist = artist_fixture()
      result = Artists.list_artists()
      assert length(result) == 1
      assert hd(result).id == artist.id
    end

    test "list_artists/0 returns empty list when no artists exist" do
      assert Artists.list_artists() == []
    end

    test "get_artist/1 returns the artist with given id" do
      artist = artist_fixture()
      assert Artists.get_artist(artist.id) == artist
    end

    test "get_artist/1 returns nil for non-existent id" do
      assert Artists.get_artist(0) == nil
    end
  end

  # ---------------------------------------------------------------------------
  # filter_artists_by_area/1
  # ---------------------------------------------------------------------------
  describe "filter_artists_by_area/1" do
    test "returns artists in the given area" do
      artist = artist_fixture(%{area_code: "M5H 2N2"})
      _other = artist_fixture(%{area_code: "V6B 2W9"})
      assert Artists.filter_artists_by_area("M5H 2N2") == [artist]
    end

    test "returns empty list when no artists match" do
      artist_fixture(%{area_code: "M5H 2N2"})
      assert Artists.filter_artists_by_area("X0X 0X0") == []
    end
  end

  # ---------------------------------------------------------------------------
  # filter_artists_by_medium/1
  # ---------------------------------------------------------------------------
  describe "filter_artists_by_medium/1" do
    test "returns artists with the given medium" do
      oil_artist = artist_fixture(%{medium: ["Oil painting"]})
      _other = artist_fixture(%{medium: ["Sculpture"]})
      assert Artists.filter_artists_by_medium("Oil painting") == [oil_artist]
    end

    test "is case-insensitive" do
      artist = artist_fixture(%{medium: ["Oil painting"]})
      assert Artists.filter_artists_by_medium("oil painting") == [artist]
    end

    test "returns empty list when no artists match" do
      artist_fixture(%{medium: ["Oil painting"]})
      assert Artists.filter_artists_by_medium("Ceramics") == []
    end
  end

  # ---------------------------------------------------------------------------
  # filter_artists/1 — combined name + medium + sort filter used by the public
  # artist index page
  # ---------------------------------------------------------------------------
  describe "filter_artists/1" do
    test "filters by nickname (partial, case-insensitive)" do
      artist = artist_fixture(%{nickname: "Elena"})
      _other = artist_fixture(%{nickname: "Marco"})
      result = Artists.filter_artists(%{"q_name" => "Elena", "q_medium" => "", "sort_by" => ""})
      assert result == [artist]
    end

    test "returns all artists when q_name is blank" do
      artist_fixture()
      artist_fixture()
      result = Artists.filter_artists(%{"q_name" => "", "q_medium" => "", "sort_by" => ""})
      assert length(result) == 2
    end

    test "filters by medium" do
      artist = artist_fixture(%{medium: ["Watercolor"]})
      _other = artist_fixture(%{medium: ["Sculpture"]})

      result =
        Artists.filter_artists(%{"q_name" => "", "q_medium" => "Watercolor", "sort_by" => ""})

      assert result == [artist]
    end

    test "returns empty list when no artists match filters" do
      artist_fixture(%{nickname: "Elena"})
      result = Artists.filter_artists(%{"q_name" => "Zephyr", "q_medium" => "", "sort_by" => ""})
      assert result == []
    end
  end

  # ---------------------------------------------------------------------------
  # filter_artists/1 — status scoping
  # These mirror the list_artists/0 tests but for the filter path specifically,
  # since filter_artists has its own with_status(:active) call.
  # ---------------------------------------------------------------------------
  describe "filter_artists/1 - status scoping" do
    test "excludes inactive artists" do
      artist_fixture(%{status: :inactive})
      result = Artists.filter_artists(%{"q_name" => "", "q_medium" => "", "sort_by" => ""})
      assert result == []
    end

    test "excludes removed artists" do
      artist_fixture(%{status: :removed})
      result = Artists.filter_artists(%{"q_name" => "", "q_medium" => "", "sort_by" => ""})
      assert result == []
    end

    test "includes active artists" do
      artist = artist_fixture(%{status: :active})
      result = Artists.filter_artists(%{"q_name" => "", "q_medium" => "", "sort_by" => ""})
      assert length(result) == 1
      assert hd(result).id == artist.id
    end
  end

  # ---------------------------------------------------------------------------
  # Creating an artist: AdminArtists.create_artist/1 (from a map, owner
  # included), which goes through Artists.create_artist/1 (a changeset
  # only, audit S-2: a page handing it a form's params would crash with
  # a FunctionClauseError rather than set an owner from them).
  # ---------------------------------------------------------------------------
  describe "creating an artist" do
    test "creates artist and default Uncategorized collection atomically" do
      assert {:ok, artist} = AdminArtists.create_artist(@valid_attrs)
      collections = Products.list_collections_for_artist(artist.id)
      assert length(collections) == 1
      assert hd(collections).name == "Uncategorized"
    end

    test "returns error changeset when artist attrs are invalid" do
      assert {:error, %Ecto.Changeset{}} = AdminArtists.create_artist(%{nickname: nil})
    end

    # New artists start inactive so they can finish onboarding before going live.
    # An admin or the onboarding completion step sets them to active.
    test "new artist defaults to inactive status" do
      {:ok, artist} = AdminArtists.create_artist(@valid_attrs)
      assert artist.status == :inactive
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — required fields (activation_changeset)
  #
  # activation_changeset is the full-profile changeset used for the final
  # onboarding save and for all subsequent profile edits.
  # ---------------------------------------------------------------------------
  describe "Artist changeset - required fields" do
    test "valid changeset with all required fields" do
      changeset = Artist.activation_changeset(%Artist{}, @valid_attrs)
      assert changeset.valid?
    end

    test "requires nickname" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :nickname, nil))
      assert "can't be blank" in errors_on(changeset).nickname
    end

    test "requires first_name" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :first_name, nil))
      assert "can't be blank" in errors_on(changeset).first_name
    end

    test "requires last_name" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :last_name, nil))
      assert "can't be blank" in errors_on(changeset).last_name
    end

    test "requires email" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :email, nil))
      assert "can't be blank" in errors_on(changeset).email
    end

    test "requires phone" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :phone, nil))
      assert "can't be blank" in errors_on(changeset).phone
    end

    test "requires bio" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :bio, nil))
      assert "can't be blank" in errors_on(changeset).bio
    end

    test "requires street_address" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :street_address, nil))

      assert "can't be blank" in errors_on(changeset).street_address
    end

    test "requires area_code" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :area_code, nil))
      assert "can't be blank" in errors_on(changeset).area_code
    end

    test "requires medium" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :medium, nil))
      assert "can't be blank" in errors_on(changeset).medium
    end

    test "allows middle_name to be nil" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :middle_name, nil))
      assert changeset.valid?
    end

    test "allows apt_info to be nil" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :apt_info, nil))
      assert changeset.valid?
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — length validations
  # ---------------------------------------------------------------------------
  describe "Artist changeset - length validations" do
    test "rejects bio shorter than 75 characters" do
      changeset =
        Artist.activation_changeset(
          %Artist{},
          Map.put(@valid_attrs, :bio, String.duplicate("a", 74))
        )

      assert errors_on(changeset).bio != []
    end

    test "accepts bio of exactly 75 characters" do
      changeset =
        Artist.activation_changeset(
          %Artist{},
          Map.put(@valid_attrs, :bio, String.duplicate("a", 75))
        )

      assert changeset.valid?
    end

    test "rejects first_name shorter than 2 characters" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :first_name, "A"))
      assert errors_on(changeset).first_name != []
    end

    test "accepts first_name of exactly 2 characters" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :first_name, "Al"))
      assert changeset.valid?
    end

    test "rejects last_name shorter than 2 characters" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :last_name, "B"))
      assert errors_on(changeset).last_name != []
    end

    test "accepts last_name of exactly 2 characters" do
      changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :last_name, "Li"))
      assert changeset.valid?
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — email validation
  # ---------------------------------------------------------------------------
  describe "Artist changeset - email validation" do
    test "accepts valid email" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :email, "test@example.com"))

      assert changeset.valid?
    end

    test "rejects email without @ sign" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :email, "notanemail"))

      assert errors_on(changeset).email != []
    end

    test "rejects email without domain extension" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :email, "user@nodot"))

      assert errors_on(changeset).email != []
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — phone validation
  # ---------------------------------------------------------------------------
  describe "Artist changeset - phone validation" do
    test "accepts standard North American format with dashes" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :phone, "416-555-1234"))

      assert changeset.valid?
    end

    test "accepts format with parentheses" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :phone, "(416) 555-1234"))

      assert changeset.valid?
    end

    test "accepts format with country code" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :phone, "+1-416-555-1234"))

      assert changeset.valid?
    end

    test "rejects non-numeric phone" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :phone, "not-a-phone"))

      assert errors_on(changeset).phone != []
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — announcement
  #
  # The announcement is an optional short text shown on the artist's public
  # profile. It is capped at 100 characters because it appears in a banner.
  # ---------------------------------------------------------------------------
  describe "Artist changeset - announcement" do
    test "accepts announcement text and active flag" do
      attrs =
        Map.merge(@valid_attrs, %{
          announcement: "Studio open this weekend!",
          announcement_active: true
        })

      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert changeset.valid?
    end

    test "announcement_active defaults to false" do
      changeset = Artist.activation_changeset(%Artist{}, @valid_attrs)
      assert Ecto.Changeset.get_field(changeset, :announcement_active) == false
    end

    test "allows announcement to be nil (vendor hasn't set one)" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :announcement, nil))

      assert changeset.valid?
    end

    # 254 characters (her choice, 2026-11-30: it fits the varchar(255)
    # column). It was 100 until then.
    test "rejects announcement over 254 characters" do
      long_text = String.duplicate("x", 255)

      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :announcement, long_text))

      assert errors_on(changeset).announcement != []
    end

    test "accepts announcement of exactly 254 characters" do
      text = String.duplicate("x", 254)

      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :announcement, text))

      assert changeset.valid?
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — status
  # ---------------------------------------------------------------------------
  describe "Artist changeset - status" do
    test "defaults to inactive" do
      changeset = Artist.activation_changeset(%Artist{}, @valid_attrs)
      assert Ecto.Changeset.get_field(changeset, :status) == :inactive
    end

    test "accepts valid status values" do
      for status <- [:active, :inactive, :removed] do
        changeset = Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :status, status))
        assert changeset.valid?, "expected #{status} to be valid"
      end
    end

    test "doesn't take a status (status changes go through Artists.change_status/2)" do
      artist = artist_fixture(%{status: :inactive})
      changeset = Artist.activation_changeset(artist, %{status: :active})
      assert Ecto.Changeset.get_change(changeset, :status) == nil
      assert Ecto.Changeset.get_change(changeset, :status_changed_at) == nil
    end

    test "does not update status_changed_at when status is unchanged" do
      artist = artist_fixture(%{status: :active})
      changeset = Artist.activation_changeset(artist, %{nickname: "New Name"})
      assert Ecto.Changeset.get_change(changeset, :status_changed_at) == nil
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — status_changeset/2
  #
  # A lightweight changeset used by soft_delete_artist/1 and status toggles.
  # It only touches the status field — other fields are ignored, so there is
  # no risk of accidentally overwriting profile data.
  # ---------------------------------------------------------------------------
  describe "Artist changeset - status_changeset/2" do
    test "changes the status field" do
      artist = artist_fixture(%{status: :inactive})
      changeset = Artist.status_changeset(artist, %{status: :active})
      assert Ecto.Changeset.get_change(changeset, :status) == :active
    end

    test "sets status_changed_at when status changes" do
      artist = artist_fixture(%{status: :inactive})
      changeset = Artist.status_changeset(artist, %{status: :removed})
      assert Ecto.Changeset.get_change(changeset, :status_changed_at) != nil
    end

    # status_changeset should not accept other fields — if it did, it could
    # be misused to overwrite bio, nickname, etc. without full validation.
    test "ignores non-status fields" do
      artist = artist_fixture()
      changeset = Artist.status_changeset(artist, %{status: :removed, nickname: "Hacker"})
      assert Ecto.Changeset.get_change(changeset, :nickname) == nil
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — delivery options
  # ---------------------------------------------------------------------------
  describe "Artist changeset - delivery options" do
    test "accepts valid delivery options" do
      attrs = Map.put(@valid_attrs, :delivery_options, ["pickup", "shipping"])
      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert changeset.valid?
    end

    test "rejects unknown delivery option values" do
      attrs = Map.put(@valid_attrs, :delivery_options, ["teleportation"])
      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert errors_on(changeset).delivery_options != []
    end

    test "accepts delivery_info with matching keys" do
      attrs =
        Map.merge(@valid_attrs, %{
          delivery_options: ["pickup", "shipping"],
          delivery_info: %{"pickup" => "By appointment", "shipping" => "Canada Post only"}
        })

      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert changeset.valid?
    end

    test "rejects delivery_info with keys not in delivery_options" do
      attrs =
        Map.merge(@valid_attrs, %{
          delivery_options: ["pickup"],
          delivery_info: %{"shipping" => "some note"}
        })

      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert errors_on(changeset).delivery_info != []
    end

    test "rejects delivery note longer than 500 characters" do
      long_note = String.duplicate("x", 501)

      attrs =
        Map.merge(@valid_attrs, %{
          delivery_options: ["pickup"],
          delivery_info: %{"pickup" => long_note}
        })

      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert errors_on(changeset).delivery_info != []
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — social links
  # ---------------------------------------------------------------------------
  describe "Artist changeset - social links" do
    test "accepts valid homepage URL" do
      changeset =
        Artist.activation_changeset(
          %Artist{},
          Map.put(@valid_attrs, :homepage, "https://www.example.com")
        )

      assert changeset.valid?
    end

    test "rejects malformed homepage URL" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :homepage, "not a url"))

      assert errors_on(changeset).homepage != []
    end

    test "accepts valid instagram URL" do
      changeset =
        Artist.activation_changeset(
          %Artist{},
          Map.put(@valid_attrs, :instagram, "https://instagram.com/myprofile")
        )

      assert changeset.valid?
    end

    test "accepts valid facebook URL" do
      changeset =
        Artist.activation_changeset(
          %Artist{},
          Map.put(@valid_attrs, :facebook, "https://facebook.com/mypage")
        )

      assert changeset.valid?
    end

    test "allows all social links to be nil" do
      attrs = Map.merge(@valid_attrs, %{homepage: nil, instagram: nil, facebook: nil})
      changeset = Artist.activation_changeset(%Artist{}, attrs)
      assert changeset.valid?
    end
  end

  # ---------------------------------------------------------------------------
  # Artist changeset — area_code (Canadian postal code) validation
  # ---------------------------------------------------------------------------
  describe "Artist changeset - area_code (Canadian postal code) validation" do
    test "accepts postal code with space" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :area_code, "M5H 2N2"))

      assert changeset.valid?
    end

    test "accepts postal code without space" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :area_code, "M5H2N2"))

      assert changeset.valid?
    end

    test "accepts lowercase postal code" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :area_code, "m5h2n2"))

      assert changeset.valid?
    end

    test "rejects US ZIP code format" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :area_code, "10001"))

      assert errors_on(changeset).area_code != []
    end

    test "rejects postal code with wrong letter/digit pattern" do
      changeset =
        Artist.activation_changeset(%Artist{}, Map.put(@valid_attrs, :area_code, "MM5 2N2"))

      assert errors_on(changeset).area_code != []
    end
  end

  # ---------------------------------------------------------------------------
  # ArtistImage context
  # ---------------------------------------------------------------------------
  describe "ArtistImage context" do
    test "create_artist_image/2 creates an image for an artist" do
      artist = artist_fixture()

      assert {:ok, image} =
               Artists.create_artist_image(artist, %{path: "/uploads/test.jpg", position: 1})

      assert image.path == "/uploads/test.jpg"
      assert image.position == 1
      assert image.artist_id == artist.id
    end

    test "a profile can have 10 photos; an 11th is refused" do
      artist = artist_fixture()
      assert Artists.max_profile_photos() == 10

      for position <- 1..10 do
        assert {:ok, _} =
                 Artists.create_artist_image(artist, %{
                   path: "/photo-#{position}.jpg",
                   position: position
                 })
      end

      assert Artists.create_artist_image(artist, %{path: "/photo-11.jpg", position: 11}) ==
               {:error, :too_many_photos}

      assert length(Artists.get_images_for_artist(artist)) == 10
    end

    test "create_artist_image/2 refuses a removed profile, and one deleted meanwhile" do
      removed = artist_fixture()
      {:ok, _} = Artists.soft_delete_artist(removed)

      assert Artists.create_artist_image(removed, %{path: "/a.jpg", position: 1}) ==
               {:error, :artist_removed}

      deleted = artist_fixture()
      {:ok, _} = Artists.hard_delete_artist(deleted)

      assert Artists.create_artist_image(deleted, %{path: "/a.jpg", position: 1}) ==
               {:error, :not_found}
    end

    test "get_images_for_artist/1 returns images ordered by position" do
      artist = artist_fixture()
      {:ok, _} = Artists.create_artist_image(artist, %{path: "/uploads/b.jpg", position: 2})
      {:ok, _} = Artists.create_artist_image(artist, %{path: "/uploads/a.jpg", position: 1})
      images = Artists.get_images_for_artist(artist)
      assert length(images) == 2
      assert hd(images).position == 1
    end

    test "get_images_for_artist/1 returns only images for the given artist" do
      artist = artist_fixture()
      other = artist_fixture()
      {:ok, _} = Artists.create_artist_image(artist, %{path: "/uploads/mine.jpg", position: 1})
      {:ok, _} = Artists.create_artist_image(other, %{path: "/uploads/theirs.jpg", position: 1})
      images = Artists.get_images_for_artist(artist)
      assert length(images) == 1
      assert hd(images).path == "/uploads/mine.jpg"
    end

    test "swap_image_positions/2 swaps positions of two images" do
      artist = artist_fixture()

      {:ok, img1} =
        Artists.create_artist_image(artist, %{path: "/uploads/first.jpg", position: 1})

      {:ok, img2} =
        Artists.create_artist_image(artist, %{path: "/uploads/second.jpg", position: 2})

      assert {:ok, _} = Artists.swap_image_positions(img1, img2)
      [reloaded_first, reloaded_second] = Artists.get_images_for_artist(artist)
      assert reloaded_first.path == "/uploads/second.jpg"
      assert reloaded_second.path == "/uploads/first.jpg"
    end

    test "delete_artist_image/1 removes the image" do
      artist = artist_fixture(%{status: :inactive})

      {:ok, image} =
        Artists.create_artist_image(artist, %{path: "/uploads/gone.jpg", position: 1})

      assert {:ok, _} = Artists.delete_artist_image(image)
      assert Artists.get_images_for_artist(artist) == []
    end
  end

  # ---------------------------------------------------------------------------
  # list_popular_artists/1 — the home page's "Popular artists"
  # ---------------------------------------------------------------------------
  describe "list_popular_artists/1" do
    # An active artist with one work for sale, added `days_ago` days ago.
    defp selling_artist(days_ago \\ 0) do
      artist = artist_fixture()
      product_fixture(%{artist_id: artist.id}) |> added_days_ago(days_ago)
      artist
    end

    # Gives the artist visible reviews with these stars (orders completed
    # long enough ago that the review window, in which reviews stay
    # hidden, is over).
    defp give_reviews(artist, stars_list) do
      for stars <- stars_list do
        buyer = user_fixture()

        order =
          order_fixture(buyer_id: buyer.id, artist_id: artist.id)
          |> complete_order(review_window_over_days())

        vendor_review_fixture(%{
          order_id: order.id,
          reviewer_id: buyer.id,
          artist_id: artist.id,
          stars: stars
        })
      end
    end

    defp added_days_ago(product, days) do
      added_at =
        DateTime.utc_now()
        |> DateTime.add(-days, :day)
        |> DateTime.truncate(:second)

      product
      |> Ecto.Changeset.change(inserted_at: added_at)
      |> Repo.update!()
    end

    defp popular_ids(count) do
      Artists.list_popular_artists(count) |> Enum.map(fn popular -> popular.artist.id end)
    end

    test "best average first, among artists with at least 3 reviews" do
      good = selling_artist()
      give_reviews(good, [4, 4, 5])
      best = selling_artist()
      give_reviews(best, [5, 5, 5])
      # A perfect average, but only 2 reviews: not counted as rated
      too_few = selling_artist(30)
      give_reviews(too_few, [5, 5])

      assert popular_ids(2) == [best.id, good.id]
    end

    test "with equal averages, more reviews first" do
      fewer = selling_artist()
      give_reviews(fewer, [5, 5, 5])
      more = selling_artist()
      give_reviews(more, [5, 5, 5, 5])

      assert popular_ids(2) == [more.id, fewer.id]
    end

    test "fills empty places with the artists who added works most recently" do
      rated = selling_artist(30)
      give_reviews(rated, [3, 3, 3])
      _older = selling_artist(20)
      newer = selling_artist(1)
      newest = selling_artist(0)

      assert popular_ids(3) == [rated.id, newest.id, newer.id]
    end

    test "leaves out artists with nothing for sale, and artists who aren't active" do
      no_works = artist_fixture()
      give_reviews(no_works, [5, 5, 5])

      all_archived = selling_artist()
      give_reviews(all_archived, [5, 5, 5])

      for product <- Products.get_products_by_artist_all_status(all_archived.id) do
        {:ok, _} = Products.soft_delete_product(admin_scope_fixture(), product)
      end

      inactive = artist_fixture(%{status: :inactive})
      product_fixture(%{artist_id: inactive.id})

      shown = selling_artist()

      assert popular_ids(3) == [shown.id]
    end

    # Featured works are the 4 newest for now (NOTES.md #23).
    test "each entry has the artist's rating and their featured works" do
      artist = artist_fixture()
      give_reviews(artist, [5, 4, 4])

      works =
        for days <- [5, 4, 3, 2, 1] do
          product_fixture(%{artist_id: artist.id}) |> added_days_ago(days)
        end

      [popular] = Artists.list_popular_artists(3)

      assert popular.artist.id == artist.id
      assert popular.rating == %{count: 3, average: 4.3}

      newest_four = works |> Enum.reverse() |> Enum.take(4) |> Enum.map(fn work -> work.id end)
      assert Enum.map(popular.works, fn work -> work.id end) == newest_four
    end
  end

  # ============================================================
  # Activation and profile photos: a profile can only become
  # :active (public) while it has at least one profile photo.
  # ============================================================

  describe "activation and profile photos" do
    test "activate_artist/1 refuses a profile without a photo" do
      artist = artist_fixture(%{status: :inactive})

      assert {:error, changeset} = Artists.activate_artist(artist)

      assert Artists.needs_profile_photo_message() in errors_on(changeset).status
      assert Artists.get_artist!(artist.id).status == :inactive
    end

    test "activate_artist/1 activates a profile that has a photo" do
      artist = artist_fixture(%{status: :inactive})
      artist_image_fixture(artist)

      assert {:ok, %Artist{status: :active}} = Artists.activate_artist(artist)
    end

    test "other edits of an :active profile without photos still work" do
      # e.g. older data, from before the rule
      artist = artist_fixture(%{status: :active})

      assert {:ok, %Artist{status: :active}} =
               Artists.update_artist(artist, %{bio: String.duplicate("z", 100)})
    end

    test "delete_artist_image/1 refuses the last photo of an :active profile" do
      artist = artist_fixture(%{status: :active})
      image = artist_image_fixture(artist)

      assert {:error, :last_photo_of_active_profile} = Artists.delete_artist_image(image)
      assert length(Artists.get_images_for_artist(artist)) == 1
    end

    test "delete_artist_image/1 removes one of several photos of an :active profile" do
      artist = artist_fixture(%{status: :active})
      first = artist_image_fixture(artist, %{position: 1})
      artist_image_fixture(artist, %{position: 2, path: "/second.jpg"})

      assert {:ok, _} = Artists.delete_artist_image(first)
      assert length(Artists.get_images_for_artist(artist)) == 1
    end

    test "delete_artist_image/1 removes the last photo of an :inactive profile" do
      artist = artist_fixture(%{status: :inactive})
      image = artist_image_fixture(artist)

      assert {:ok, _} = Artists.delete_artist_image(image)
      assert Artists.get_images_for_artist(artist) == []
    end

    test "deactivating doesn't need a photo" do
      artist = artist_fixture(%{status: :active})

      assert {:ok, %Artist{status: :inactive}} = Artists.deactivate_artist(artist)
    end
  end

  # ---------------------------------------------------------------------------
  # A removed profile can't be changed (audit S-8, 2026-12-02)
  #
  # Each test removes the profile and then uses the struct from *before*
  # the removal, as a page opened earlier would.
  # ---------------------------------------------------------------------------
  describe "a removed profile can't be changed" do
    setup do
      artist = artist_fixture()
      photo1 = artist_image_fixture(artist)
      photo2 = artist_image_fixture(artist, %{path: "/second.jpg", position: 2})
      {:ok, _removed} = Artists.soft_delete_artist(artist)
      %{artist: artist, photo1: photo1, photo2: photo2}
    end

    test "its fields", %{artist: stale} do
      assert Artists.update_artist(stale, %{bio: String.duplicate("New bio. ", 10)}) ==
               {:error, :artist_removed}

      changeset = Artists.change_artist(stale, %{nickname: "renamed"})
      assert Artists.update_artist(changeset) == {:error, :artist_removed}
      assert Artists.save_onboarding_progress(changeset, 3) == {:error, :artist_removed}

      assert Artists.update_pickup_defaults(stale, %{default_pickup_address: "1 Elm St"}) ==
               {:error, :artist_removed}

      unchanged = Artists.get_artist!(stale.id)
      assert unchanged.nickname == stale.nickname
      assert unchanged.default_pickup_address == stale.default_pickup_address
    end

    test "its photos", %{photo1: photo1, photo2: photo2} do
      assert Artists.swap_image_positions(photo1, photo2) == {:error, :artist_removed}
      assert Artists.delete_artist_image(photo1) == {:error, :artist_removed}

      assert Repo.get!(ArtistImage, photo1.id).position == 1
      assert Repo.get!(ArtistImage, photo2.id).position == 2
    end

    test "a dashboard opened before the removal can't hide it (make it :inactive)" do
      stale = artist_fixture()
      product = product_fixture(%{artist_id: stale.id})
      {:ok, _removed} = Artists.soft_delete_artist(stale)

      # Put the work back to :available by hand (the removal archived
      # it), so that the cascade in deactivate_artist/1 has something to
      # change, and we can see that change undone.
      Repo.update_all(from(p in Products.Product, where: p.id == ^product.id),
        set: [status: "available"]
      )

      # stale.status is still :active.
      assert Artists.deactivate_artist(stale) == {:error, :not_active}

      assert Artists.get_artist!(stale.id).status == :removed
      assert Products.get_product!(product.id).status == :available
    end

    test "the admin form can still edit it, and restore it", %{artist: stale} do
      assert {:ok, edited} = AdminArtists.update_artist(stale, %{nickname: "fixed-by-admin"})
      assert edited.nickname == "fixed-by-admin"

      assert {:ok, restored} = Artists.change_status(Artists.get_artist!(stale.id), "inactive")
      assert restored.status == :inactive
    end

    test "removing a profile that was deleted meanwhile gives :not_found" do
      artist = artist_fixture()
      {:ok, _} = Artists.hard_delete_artist(artist)

      assert Artists.soft_delete_artist(artist) == {:error, :not_found}
    end

    test "an :inactive profile can still be changed" do
      artist = artist_fixture()
      {:ok, hidden} = Artists.deactivate_artist(artist)

      assert {:ok, _} = Artists.update_artist(hidden, %{nickname: "still-mine"})
    end
  end
end
