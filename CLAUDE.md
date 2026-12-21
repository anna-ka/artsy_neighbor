# Artsy Neighbor

## What this is

A Phoenix LiveView app for a **local art marketplace**: independent artists (vendors)
set up a public profile and product catalog, local buyers browse and order, pickup
(or eventually delivery) gets arranged directly between buyer and vendor, and after
the order completes both sides can leave reviews. Think "farmers market for art,"
online.

For now, it is designed for one city: Victoria, BC. But the hope is to have multiple independent instances running 
in various cities in Canada.

Victoria's population skews older: many artists on the site will be over
60, a good share over 50, and likely most over 40. UI should be intuitive
and easy rather than flashy — see the design principles under
"Order of work" in `NOTES.md`.

The developer working on this project is a professional researcher in natural
language processing, not a professional software developer. She understands
programming well, but this is her first web dev project and her first Elixir and
Phoenix project. She relies on Claude for guidance on architecture, security,
workflow, and coding style. For any such guidance, suggest it and ask her to
confirm before acting on it.

This shapes a few things worth keeping in mind while working on it:

- **Vendors are individuals, not companies.** Products, pricing, and availability
  are set by the artist themselves through `/vendor/*`. There's no multi-seat
  vendor accounts.
- **Trust is local and asymmetric.** Buyer and vendor coordinate pickup logistics
  through a real conversation thread tied to the order, not just a status field —
  see Order Flow below.
- **Removal is usually soft.** An artist or product going away shouldn't retroactively
  break past orders/reviews, so the default is to hide (`:inactive` / `:removed` /
  `:unavailable` / `:archived`), not delete. Hard delete exists only as an explicit admin/testing
  action — see `Artists.hard_delete_artist/1`. The convention (rolled out in
  `docs/plans/2026-09-17-entity-removal-consistency.md`): an entity gets
  `soft_delete_<entity>/1` (default, reversible — usually paired with
  `restore_<entity>/1`) and, where a hard path is kept at all,
  `hard_delete_<entity>/1` (rare, admin/testing-only, irreversible). Hard
  deletes that must also clean up polymorphic `Flag` rows go through the shared
  `ArtsyNeighbor.HardDelete.delete_with_flags/2` (`lib/artsy_neighbor/hard_delete.ex`),
  which also deletes the photo files of image rows that go with it.
  Anything that deletes an image row must delete its files after the
  commit (`Images.delete_files/1`, or `Images.delete_files_of_deleted_row/1`
  on a single delete's result); soft deletes keep the files.
  User has `suspend_user/1`, `soft_delete_user/1` and `restore_user/1`
  but no hard delete (see the User schema note below).
- **Payments aren't live yet.** The plan (decided 2026-12-11) is card
  payment through the site, likely Stripe Connect: the site takes its
  fee, and the card is a minimal safety check. Cash or e-transfer at
  pick-up is not encouraged and not built for (maybe later, see
  `NOTES.md`). A payment plan doc comes before any code (see
  `docs/plans/2026-12-09-first-test-round-triage.md`). Stripe-shaped
  functions are stubbed with `Logger` calls until then.

## Roles & routing

- Public (no auth) — browse artists/products, `/artist/:id`, `/artist/:id/store`
- `:vendor` — an authenticated user with an artist profile → `/vendor/*`
  (dashboard, product management, profile, sales/orders). A vendor whose
  profile is `:removed` is sent to `/vendor/removed` instead (the guards
  in `user_auth.ex`); the rest of the site works for them as for any user.
  A removed artist can change nothing: messages (sending, deleting),
  profile, photos, orders as vendor, reviews of buyers, reports of
  buyers all refuse with `{:error, :artist_removed}`, checked on the
  database row in the context (a page opened before the removal still
  has the old status). Buyers see a warning in conversations with them,
  also when the artist's user account is suspended
  (`Artists.warning_for_buyers/1`).
- Buyer — any authenticated user, not a distinct role → `/orders/*`
- `:admin` → `/admin/*` (artist/product/category management, moderation)

Router: `lib/artsy_neighbor_web/router.ex`

## Stack

Elixir 1.20 / Erlang 29, Phoenix 1.8 + LiveView 1.2, Postgres (`ecto_sql`), Tailwind + esbuild for assets,
Swoosh for mail (Postmark on the deployed site, `docs/mail.md`; the dev
mailbox at `/dev/mailbox` on the laptop), Argon2 for password hashing,
Bandit as the web server. No JS framework — LiveView + a little JS hooks where
needed.

## Commands

```
mix setup              # deps, db create+migrate+seed, assets
mix test                # runs ecto.create/migrate --quiet first, then the suite
mix precommit           # compile --warnings-as-errors, deps.unlock --unused, format, test — run before committing
mix phx.server           # dev server
```

On macOS 27 the Tailwind binary that `mix tailwind.install` downloads
into `_build/` has an invalid code signature and is killed on start
(exit 137): the stylesheet silently stops rebuilding while pages still
load the old `app.css`. After every fresh download (a Tailwind version
bump, a deleted `_build/`): `codesign --force -s - _build/tailwind-macos-arm64*`,
check with `codesign -v _build/tailwind-macos-arm64`. Not an issue on
Fly (Linux).

## Key file paths

- Router: `lib/artsy_neighbor_web/router.ex`
- Contexts: `lib/artsy_neighbor/{artists,products,orders,reviews,conversations}.ex`
- Vendor dashboard: `lib/artsy_neighbor_web/live/vendor_live/dashboard.ex`
- Vendor product form: `lib/artsy_neighbor_web/live/vendor_live/product_form.ex`
- Vendor profile form: `lib/artsy_neighbor_web/live/vendor_live/profile/form.ex`
- Vendor sales: `lib/artsy_neighbor_web/live/vendor_live/orders_index.ex`,
  `orders_show.ex`
- Artist public pages: `lib/artsy_neighbor_web/live/artist_live/show.ex`, `store.ex`
- Buyer order history: `lib/artsy_neighbor_web/live/order_live/index.ex`, `detail.ex`
- Admin artist management: `lib/artsy_neighbor_web/live/admin_artist_live/index.ex`
- Layouts: `lib/artsy_neighbor_web/components/layouts.ex`
- Photos: `lib/artsy_neighbor/images.ex` (check, resize, store; `Images.url/2`;
  libvips may use only the readers of our formats, set once at startup by
  `Images.allow_only_accepted_formats/0` and checked before every deploy
  by `Release.migrate/0` — never call it again while the app runs),
  `lib/artsy_neighbor/storage.ex` + `storage/local.ex`,
  `lib/artsy_neighbor/images/limiter.ex`,
  `lib/artsy_neighbor/images/prepared_folders.ex` (temporary folders of
  photos checked on pick, deleted when the page closes); form side:
  `lib/artsy_neighbor_web/photo_uploads.ex`, plus the browser hook that
  shrinks big photos before upload, `assets/js/photo_shrink.js`. Plans:
  `docs/plans/2026-10-28-image-storage-and-resizing.md`,
  `docs/plans/2026-11-19-browser-shrinking-and-early-processing.md`
- Sample data (dev seeds and the Fly preview): `lib/artsy_neighbor/sample_data.ex`
  (add-only, photos through `Images.process_upload/3`), the data in
  `priv/repo/sample_data/*.exs`; `seeds.exs` wipes first and then uses it,
  `demo_data.exs` adds only the demo artists, on Fly
  `Release.add_sample_data/0`; `remove_sample_data/0` and
  `check_before_launch/0` take it away again (`docs/deploy.md` §5.1)
- Uploads (dev only — see `NOTES.md`): public sizes in
  `priv/static/uploads/{products,artists}/`, private `source.webp` in
  `priv/private_uploads/`; older uploads/seed images in
  `priv/static/uploads/` and `priv/static/images/`

## Conventions

### Code style

Because the developer is new to Elixir and web programming (see above),
favor explicit, readable code over dense/clever one-liners as long as it
doesn't cost real efficiency.

- Avoid `&`-capture shorthand for anonymous functions (e.g.
  `&Map.get(attrs, &1)`, `&is_nil/1`). Prefer a named `fn x -> ... end`
  body, or a small named helper function, so the reader doesn't have to
  mentally expand the shorthand.
- Abstractions are OK, but dense syntax is not desirable. Elaborate
  abstractions merit a comment.

- Layout variant string: `"public"` | `"admin"` | `"vendor"` — passed to
  `Layouts.artsy_main`.
- `current_scope.artist` is the logged-in vendor's artist profile;
  `current_scope.user` is the underlying user. A user only has an `artist` once
  they've onboarded as a vendor.
- `artist_id` is always injected server-side in vendor forms from
  `current_scope.artist` — never trust an `artist_id` coming from params.
  Likewise an artist profile's owner (`user_id`) and onboarding state are
  never cast by the vendor changesets; see Artist below.
- The `Orders` functions that change an order take the caller's
  `current_scope` as their first argument and work out the role
  (buyer / vendor / admin) themselves, refusing anyone else with
  `{:error, :unauthorized}`. Never pass a role in. See "Who is acting"
  at the top of `lib/artsy_neighbor/orders.ex`. Every change to an
  existing order goes through `with_locked_order/4` (see "One change
  at a time" there): it locks the order, reads it again, and decides
  from that, never from the struct the page passed in; the
  conversation is told after the commit. One addition is
  `complete_pickup/3`: it also takes the order as the buyer saw it, and
  refuses (`:order_changed`) if the order's works, quantities, prices or
  total now differ. The two functions that change orders without a
  scope cancel open orders when an account is closed, never called by
  a page: `cancel_open_orders_of_artist/2` (a step inside the
  transaction of `Artists.soft_delete_artist/1` or
  `hide_artist_of_suspended_user/1`) and `cancel_open_orders_of_buyer/1`
  (a step of `Accounts.suspend_user/1` / `soft_delete_user/1`).
  `create_order/4` refuses a buyer whose account is no longer `:active`
  (read under a share lock, after the artist's row).
- `Products` works the same way for every change to a work, its photos
  or a collection: the scope comes first, and the role is the owner
  (the scope's artist profile) or an admin. An owner whose profile is
  `:removed` gets `{:error, :artist_removed}` (they can still see their
  works). The check uses the row as it is now, locked in the change's
  own transaction, never the struct the page passed in (it may be
  stale); something deleted meanwhile gives `{:error, :not_found}`.
  Vendor pages look things up with `Products.get_own_product/2`
  and `get_own_collection/2` (nil for someone else's) and parse ids
  with `ArtsyNeighborWeb.Params.parse_id/1`, never `String.to_integer`.
  `AdminProducts` refuses non-admins too. See "Who is acting" at the top
  of `lib/artsy_neighbor/products.ex`.
- `Reviews` too: writing, changing and deleting a review take the scope
  first and decide from the database (the order read again, the review
  locked), never from what the page passed in. The buyer writes the
  reviews of the vendor and of the works, the order's artist the review
  of the buyer; who a review is by and about is set from the scope and
  the order (the changesets cast only `stars` and `body`). An admin's
  scope can delete any review; nobody else's can change another's. See
  "Who is acting" at the top of `lib/artsy_neighbor/reviews.ex`. The
  test fixtures put review rows in directly, without these rules.
- Public queries for artists/products/categories always filter by status — see
  `Artists.filter_artists/1`, `Artists.list_artists/0`,
  `Products.only_available/1`, `Categories.list_categories/0`. There is no
  "all statuses" query without an explicit admin-only function name
  (`list_<entity>_all_status/0`). Contexts with a status field also expose a
  composable `with_status(query, status)` filter (`nil` = no filter).
- Every changeset that takes text people type calls
  `ArtsyNeighbor.TypedText.remove_null_characters/1` right after `cast`
  (Postgres refuses null characters). A changeset for a form also has a
  length limit for each text field. `typed_text_test.exs` checks both, so
  a new changeset for a form needs a line in its `changesets/0`. (Text
  the server builds from typed fields, like a pick-up event's body, only
  removes null characters: its parts already have limits.)
- Rate limits: every limit is one line of the table `@limits` in
  `lib/artsy_neighbor/rate_limit.ex` (change numbers only there), and
  what a refused person is told is `RateLimit.refusal_message/2` in
  the same file. Pages and the log-in controller call
  `RateLimit.check/2` before the action, which counts it (for typed
  things, after the form's own checks pass, so a mistake doesn't
  count); only where a success can't be faked cheaply is it
  `check_without_counting/2`, then `record/2` once it worked
  (registration, email change). A new conversation goes through
  `Conversations.open_conversation_with_artist/2`, photos through
  `PhotoUploads`, repeatable order changes through
  `within_order_change_limit/2` in `ConversationLive.Show`.
  `RateLimit.reset/2` lets someone in again (console). Per-IP limits take the address from
  `ArtsyNeighborWeb.Plugs.ClientIp` (`conn.assigns.client_ip`, or
  `ClientIp.from_session/1` in a LiveView's `mount`). Never log the
  email or IP of a refusal.
- Back navigation uses `return_to` + `return_label` query params rather than
  browser history. Pages read them only through
  `ArtsyNeighborWeb.Params.parse_back_link/1` (a path on this site, and a
  label from `Params.back_labels/0`); a new label must be added to that
  list (`back_labels_test.exs` checks).
- `ProductImage` / `ArtistImage` field is `path`, not `url`. It holds either an
  old-style web path starting with `/` or a storage key (a folder of sizes).
  Never put it in `src=` directly: always `Images.url(image.path, size)` with
  `:thumb` (cards, lists, small photos), `:medium` (product page photo) or
  `:large` (large view) — see step 3 of the image plan for which size where.
  For "the cover photo" of a product or artist use
  `Images.first_url(images, size, placeholder)` (sorts by `position`), not
  `List.first`. A test (`image_display_test.exs`) fails on any `.path` in
  `lib/artsy_neighbor_web` without `Images.url(`.
- **Placeholders are a display choice, not data.** When something has no
  picture, store `nil` (or no image row), never the placeholder's path. Pages
  pick the placeholder when they draw the picture, with
  `Images.placeholder(:artist | :product | :category)` or
  `Images.or_placeholder(path, kind)`; never write a placeholder path in a
  page. That way changing a placeholder never needs a database update.
  New photos only go in through `Images`, never by copying the uploaded
  file: the forms (via `PhotoUploads`) use its two halves,
  `Images.prepare_upload/4` when a photo has uploaded and
  `Images.store_prepared/2` at Save; everything else (sample data, the
  timing tool) uses `Images.process_upload/3`, which is both together.

## Git and GitHub

- Claude commits only after an explicit request or approval, and never
  pushes to a remote — pushing is always done by the developer.
- Claude drafts each commit message in `COMMIT_MSG.txt` at the repo root
  (gitignored, overwritten for every commit). The developer reviews/edits
  it there; on approval Claude commits with `git commit -F COMMIT_MSG.txt`.

### Commit message style

Commit messages should be easy to skim and read like plain prose, not
pseudocode.

- **Line 1: a headline** that makes sense on its own, in the past tense,
  ~70 characters max. It's what `git log --oneline` and GitHub show.
- **`SUMMARY:` block**: 1–8 short lines giving the overview of the commit.
- **Then one block per area of work** (a file, context, or feature), each
  with a short label and hyphenated items.
- Past tense, short sentences, lines wrapped at ~72 characters.
- The `Co-Authored-By:` trailer, when used, goes last.

Example:

```
Added the agreed order of work to NOTES.md and Git rules to CLAUDE.md

SUMMARY:
- Recorded the plan for what to build next, in order.
- Wrote down the Git workflow: commit only on approval, never push.

NOTES.md:
- Added an "Order of work" section.
- Added new backlog items.

.gitignore:
- Ignored COMMIT_MSG.txt.
```

## Schemas (key fields)

**Artist** (`lib/artsy_neighbor/artists/artist.ex`)
- `status` — `:active` | `:inactive` | `:removed`, default `:inactive`;
  `status_changed_at` auto-set on change
- `delivery_options` — `{:array, :string}`, default `["pickup"]`;
  `delivery_info` — map, keys match `delivery_options`, values are note strings.
  Delivery exists only in the database: nothing lets a buyer choose it,
  and `Orders.complete_pickup/3` has no delivery clause (not planned for
  launch).
- `onboarding_complete` — bool, set true on final profile save
- `homepage`, `instagram`, `facebook` — optional URL strings
- Four changesets: `registration_changeset` (step 1 only), `activation_changeset`
  (full profile), `admin_changeset` (full profile + owner), `status_changeset`
  (status only). The vendor-facing two do NOT cast `status`, `user_id`,
  `onboarding_step` or `onboarding_complete`: the server sets those
  (owner on the struct, onboarding with `put_change`). Only
  `admin_changeset` takes `user_id`, used only through `AdminArtists`
  (the admin form, test fixtures). `Artists.create_artist/1` takes a
  changeset only; creating a profile from a map of params with an owner
  is `AdminArtists.create_artist/1`. Never give either a vendor form's
  params.
- One profile per user: `artists.user_id` is a unique index (several
  `NULL`s are allowed). `Artists.get_artist_by_user_id/1` runs on every
  request (`Accounts.Scope`) and would crash on a duplicate.
- Status changes go through `Artists` functions, not `update_artist/2`:
  `activate_artist/1` (refused without a profile photo),
  `deactivate_artist/1`, `soft_delete_artist/1`, or the dispatcher
  `change_status/2` (used by the admin form). Removing the last photo of an
  `:active` artist is refused.
- `soft_delete_artist/1` also cancels the artist's open orders
  (`:requested`/`:confirmed`), each with a message from the platform in
  the order's conversation, sent after the commit
  (`Orders.cancel_open_orders_of_artist/2`). It locks the artist's
  row first; `Orders.create_order/4` takes a share lock on it, so no order
  slips in meanwhile. `restore_artist/1` doesn't bring the orders back.
- **Lock order: the artist's row first**, then what is changed (works,
  collections, photos, orders), so a removal and a change take turns
  instead of deadlocking. Removing/hiding locks the artist for update;
  `Products`, `Conversations`, `Reviews` and `create_order/4` lock it
  for share (`Artists.removed_with_share_lock?/1` for "is it removed?").
  Only a change to an existing order locks the order first and reads the
  artist without a lock. A conversation's row is always locked last
  (`Conversations.record_new_event/2`, when a message or order event
  is saved). See "Removed profiles" in `artists.ex`.
- The vendor-facing writes in `Artists` (`update_artist`,
  `save_onboarding_progress`, photo swap/delete, pick-up defaults) refuse
  a `:removed` profile, for admins too ("Removed profiles" in
  `artists.ex`). The admin form edits through
  `update_artist_any_status/1` (via `AdminArtists.update_artist/2`) so it
  can still fix and restore a removed profile.
- `filter_artists/1` and `list_artists/0` always scope to `status: :active`;
  `list_artists_all_status/0` is the admin-only escape hatch — all statuses,
  sorted active → inactive → removed, then nickname

**Product** (`lib/artsy_neighbor/products/product.ex`)
- `status` — `:draft` | `:available` | `:unavailable` | `:archived`, default
  `:draft`. `Product.changeset` does NOT cast `status`; only
  `publish_product/2`, `soft_delete_product/2`, `restore_product/2` and
  `delete_product_image/2` change it. A product needs at least one photo to be
  `:available`; removing its last photo moves it back to `:draft`.
- Owner: `Product.changeset` does NOT cast `artist_id` either.
  `Products.create_product/2` takes the owner from the scope
  (`scope.artist`); `update_product/3` never changes it. Only
  `Product.admin_changeset/2` takes it, used only through
  `AdminProducts` (the admin product form). Both go through
  `Products.save_product/1`, which puts a product with no collection
  into the default one and refuses another artist's collection.
- Positions: `Product.changeset` doesn't cast `position`, and
  `ProductImage.changeset` doesn't cast `product_id` (set on the
  struct). Reordering goes through the `swap_*_positions/3` functions
  and each schema's `position_changeset/2`.
- When an artist is soft-deleted (`Artists.soft_delete_artist/1`), all their
  products go `:archived` — not deleted, and unconditionally (even ones
  already `:archived` individually). When an artist transitions from
  `:active` to `:inactive` — only ever through `Artists.deactivate_artist/1`,
  which the vendor dashboard's toggle calls directly and the admin edit
  form's status dropdown reaches through `Artists.change_status/2`
  (`Artists.update_artist/2` never changes the status) — only their
  `:available` products go `:unavailable`, a lighter, reversible-in-spirit
  pause that leaves already-`:archived` products alone. Neither
  transition reverses automatically — restoring the artist doesn't restore
  their products; that's a separate, still-manual step
  (`Products.restore_product/2`, itself gated on the artist being `:active`).
- `only_available/1` requires `status == :available`, `artist_id` not nil,
  AND the owning artist's own `status == :active` (checked via a subquery,
  not a join, since callers sometimes already join `:artist` themselves) —
  this is deliberately redundant with the cascades above (defense in
  depth): even if some write path sets a product `:available` without going
  through the dedicated cascade/guard functions, it still won't surface
  publicly with a non-`:active` artist attached.

**Category** (`lib/artsy_neighbor/categories/categories/category.ex`)
- `status` — `:active` | `:archived`, default `:active`
- `list_categories/0` and `list_categories_ordered_by_time/0` scope to
  `:active`; `list_categories_all_status/0` is the admin escape hatch
- `soft_delete_category/1` / `restore_category/1`; `AdminCategories.hard_delete_category/1`
  is a plain delete (`products.category_id` is `on_delete: :nilify_all`, and
  categories can't be flagged, so no flag cleanup is needed)

**ProductCollection** (`lib/artsy_neighbor/products/product_collection.ex`)
- `is_default` — every artist has exactly one default collection (made
  with the profile; a unique index allows only one), where works with
  no other collection go. It always comes last, on the dashboard and
  on the public pages. Recognise it by `is_default`, never by
  its name: it starts as "Uncategorized" but may be renamed. It can't be
  deleted (`Products.delete_collection/2` refuses it).
- The changeset takes only `name`; `Products.create_collection/2` takes
  the owner from the scope and works out the position. Reordering
  goes through `position_changeset/2`.

**Conversations** — `buyer_id`/`artist_id` are nullable (see migration
`20260817000002_allow_null_participants_in_conversations`) because system
messages need both to be nil.
- `status` — `:active` | `:archived`, default `:active`. Every
  `list_conversations_for_*` and unread-count query scopes to `:active`, so an
  archived thread doesn't keep surfacing the unread dot.
  `soft_delete_conversation/1` / `restore_conversation/1`;
  `hard_delete_conversation_dev/1` isn't compiled into `:prod` builds.

**ConversationEvent** (messages and order status-change events)
- `status` — `:active` | `:deleted`, default `:active`
- `Conversations.soft_delete_event/2` only works on `event_type: :message`
  rows, and only for the user who sent them; `:status_change` events are the
  order's audit trail and are never deletable. A deleted message renders as
  a "message deleted" placeholder (see `ConversationLive.Show`) rather than
  disappearing, so replies keep their context.

**Order** — full state machine and the conversation/token mechanics around pickup
scheduling are nontrivial enough to warrant their own read: see
`lib/artsy_neighbor/orders.ex` and `lib/artsy_neighbor/orders/order.ex` directly,
and the order tests (`test/artsy_neighbor/orders_test.exs`) for how state
transitions are actually expected to behave — an order can be confirmed or not,
have a pickup scheduled/rescheduled or not, and have a pickup token issued or not,
somewhat independently, so don't assume a status field alone tells you what's
allowed.

**Reviews** — three kinds tied to an order: vendor review, buyer review,
per-product review. See `lib/artsy_neighbor/reviews.ex`.
- Two windows ("Windows" in `reviews.ex`): a review can be written for 14
  days after the order is completed (the review window; reviews stay
  hidden from the public for the same days unless both sides have
  written), and changed or deleted for 30 days after it was submitted
  (the edit window, also after the review window). Every check goes
  through `review_window_closes_at/1` / `review_window_open?/1` /
  `within_edit_window?/1` (and the same cutoff in the queries); never
  compare days by hand.
- `status` — `:active` | `:removed`, default `:active`, on all three schemas.
  The per-order getters only show `:active` reviews, but "has this side
  written one?" counts a `:removed` row too
  (`vendor_review_written?/1`, `buyer_review_written?/1`, the visibility
  queries): deleting one's own review must not hide the other side's again.
- `soft_delete_*_review/2` (scope, review) is the normal delete, by the
  writer within the edit window or by an admin at any time. An admin's
  delete sets `removed_by_admin`, and such a review can't be written
  again (`{:error, :removed_by_admin}`; the pages say "Removed by the
  site's team"); one its writer deleted can be;
  `hard_delete_*_review/1` is the exceptional one (no scope, console and
  tests only; via `HardDelete`, cleans up flags on the review).
- Re-submitting after a soft delete **revives** the existing `:removed` row
  instead of inserting a new one (the unique index on `order_id`, or
  `order_id`+`product_id` for product reviews, would otherwise block it) — see `save_new_review/3`.
  It counts as writing a new review: the review window must be open, and
  the edit window starts again. Never for a row with `removed_by_admin`.
- Reports (`Flag`): people can report a vendor, work, buyer or artist
  review at `/flag/:subject_type/:subject_id` (`FlagLive.New`,
  `Reviews.create_flag/1`). Reports are only stored: no admin page
  shows them yet (planned in NOTES' order of work).

**User** (`lib/artsy_neighbor/accounts/user.ex`)
- `status` — `:active` | `:suspended` | `:removed`, default `:active`;
  `status_changed_at` auto-set on change; `status_changeset/2`
- Only an `:active` user can log in or stay logged in: the session and
  magic-link token queries (`UserToken`) find only `:active` users,
  `Accounts.check_password_login/2` refuses the others (the log-in page
  then says the account is suspended or removed, only after the right
  password),
  and `deliver_login_instructions/2` sends them nothing.
- The status changes only through `Accounts.suspend_user/1`,
  `soft_delete_user/1` (status `:removed`) and `restore_user/1` (see
  "Suspending, removing and restoring a user" in `accounts.ex`).
  Suspending hides the user's artist profile
  (`Artists.hide_artist_of_suspended_user/1`), removing removes it
  (`soft_delete_artist/1`); both cancel the open orders, as artist and
  as buyer, and delete all the user's tokens, which they return for
  `UserAuth.disconnect_sessions/1` (closes open pages), also when a
  later step fails (`{:error, reason, tokens}`). Restoring
  brings back only the account; `Artists.activate_artist/1` and
  `restore_artist/1` refuse (`{:error, :owner_not_active}`) while the
  owner's account isn't `:active`. No page calls these yet: console
  only, `Release.suspend_user/1`, `remove_user/1`, `restore_user/1`
  (`docs/deploy.md` §6); admin buttons come with the minimal admin
  pages (first round, item 5 of "Order of work" in NOTES).
- No hard delete. Several FKs to `users` (`orders.buyer_id`, the review
  `reviewer_id`s, `flags.reporter_id`, plus the polymorphic `"buyer"` flag
  subject) each need a product decision first. The likely future direction is
  anonymization, not hard delete — see `NOTES.md`.
- `Accounts.list_users/0` returns all statuses (users are never listed
  publicly), sorted active → suspended → removed, then username.

## Known issues, deferred work, backlog

All of it lives in **`NOTES.md`** at the repo root, not here. It has sections
for known bugs, known limitations / deliberately deferred design choices
(dev-only upload storage, no real payments, schema-only delivery, the
unfinished flag-moderation UI, ...), small deferred follow-ups, the next
feature chunks, and tech debt. Read it before starting a new piece of work,
and update it directly (add, edit, or delete bullets) as things change.

