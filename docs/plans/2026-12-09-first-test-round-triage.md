# Triage of NOTES for the test rounds (draft, 2026-12-09, updated 2026-12-10)

Step 1 of "Re-planning for the first test round" in `NOTES.md`. Every
open item in `NOTES.md` and the audit's open findings (`docs/private/`),
sorted by when it's needed. **Claude's draft, corrected by the
developer: change it freely.** Once agreed, it replaces "Order of work"
in `NOTES.md` (step 4), and the stale bullets at the end get deleted
there.

## The three rounds (decided 2026-12-10)

1. **First round:** ~10 friends and family in Victoria, behind the
   site password, mostly looking at the artist side.
2. **Second round:** 20–30 artists she doesn't know personally. Close
   to a trial launch, but not yet public.
3. **Public launch.**

Feedback from each round is worked in before the next.

How items were sorted. An item goes **before the first round** only if:
- it stops a friend from getting in or from doing one of the five
  things we want to learn about (onboarding, their shop, messages, ...);
- or friends would trip over it or find it obviously broken or ugly,
  so their feedback would be spent on things we already know;
- or it concerns their own data being shown or kept wrongly.

**Before the second round** is what matters once the testers are
strangers: admin tools and moderation, hearing about problems without
being told (logging, alerts), backups of data that isn't ours, privacy
terms, and the reworks the first round's feedback asks for.
**Before launch** is what matters for the public and for money: payments,
the law, a human security review, scale.

## Her decisions (2026-12-10)

1. **Real mail before the first round**, from the domain she owns,
   `localpalette.ca`.
2. **About 10 sample profiles, clearly marked as not real, plus two
   real ones:** her own and probably her daughter's. The samples should
   look good, but say plainly that they aren't real artists. An empty
   site would confuse testers.
3. **Testers' data is wiped by default** after the round, but first
   saved into a "tester seeds" file, so a tester who asks can have their
   profile restored (as an inactive profile).
4. **Admin tools after the first round (tentative)**, the console being
   enough for friends. **Definitely before the second round.**

## UI gaps from the walk-through (to be filled in)

Step 2 of the re-planning: she walks through the site as a tester would
and writes down every UI gap and moment of friction, one line each,
rough is fine. Claude then sorts them into the groups below. Claude can
drive the preview with the browser tool while she watches, or she does
it alone.

Suggested route, once on a phone and once on a laptop:
1. Logged out: home page, the artists list, an artist page and its
   tabs, the works list and filters, a work's page.
2. Register with a new email, confirm, log in. (Needs real mail, or do
   it on dev with `/dev/mailbox`.)
3. Become an artist: every onboarding step; stop halfway and come back.
4. The dashboard: add a work with photos from the phone, edit it,
   reorder photos, make a collection, archive a work, hide and show
   the profile.
5. Your own public page and its preview.
6. With a second account as buyer: message the artist, request to buy,
   confirm as the artist, schedule a pick-up, complete it, review both
   ways.
7. Settings: change password and email; log out; log in with password
   and with an email link.

For each page: what's confusing, ugly, too small, missing, or needs
more than one try.

Findings:
- (her notes here)

---

## Before the first round

**Getting in and the site running**
- **Real mail from `localpalette.ca`** (decision 1; #2, #10, step 5).
  Pick a mail-sending service (a choice to make together: price, where
  it keeps data, how easy the setup is), add its DNS records for the
  domain (SPF, DKIM, DMARC, so mail doesn't land in spam), the sender
  address (e.g. `hello@localpalette.ca`), and a real mailbox for that
  address so testers can write back. Test registration, log-in links,
  email change and the review emails with real inboxes (#10). Step by
  step, written into `docs/deploy.md`. *Blocks everyone: today nobody
  can sign up.*
- **The site on `localpalette.ca`** (a test address on it, or the bare
  domain: to decide), and photos from `photos.localpalette.ca` (#41).
  *A friend with Malwarebytes or similar sees no photos today.*
- **About 10 sample profiles, clearly marked** (decision 2). Pick and
  polish ~10 from the 13 we have; a visible "Sample artist, not a real
  person" mark on their page, cards and works; random passwords (audit
  S-18: any friend with the site password could log in as one today).
  To settle: can testers message or order from a sample artist (best:
  no, with a plain sentence saying why)? Probably a field on the
  artist (`is_sample`), so pages know. *New item.*
  Next to them, **two real profiles**: hers and probably her
  daughter's, without the mark, made with real accounts. Today her
  studio is part of the sample data (`anna.demo@example.com`, linked to
  the admin account), so it has to come out of the sample data. Real
  profiles aren't wiped with the testers' data and aren't removed with
  the samples at launch.
- **Start the preview's database over** with the new sample data
  (your earlier plan; empty both photo buckets with it, #42). The
  natural moment to move to Postgres 18 (Tech debt) and to check the
  database user isn't a superuser (audit S-16). To decide: worth doing
  now, or just `remove_sample_data` + the new samples.
- Keep one Fly Machine always running (`min_machines_running = 1`,
  audit E-5). *Otherwise every first visit waits for the server to
  start, and photo processing starts slow (Fly's CPU burst, step 2c
  item 3).*
- Set the home page's featured work to a real one
  (`HOME_HERO_PRODUCT_ID`, #30) after the database changes. *Otherwise
  the hero has no credit, or credits a removed artist.*
- A way for friends to send feedback: `/contactus` shows a form that
  sends nothing (audit C-13). Replace it with the new mailbox's
  address, or make the form send to it. *Friends would believe they
  told us something.*
- A short note for friends: it's a test; their data is wiped
  afterwards unless they ask to keep it (decision 3); don't use real
  pick-up addresses unless they want to. *New item.*
- Take a `pg_dump` of the preview before the round and at its end.
  *Cheap; the regular backups come before the second round.*

**What everyone sees first**
- The name **LocalPalette** in the header, page titles (still "Artsy
  Neighbor") and email sender (#14, audit C-13). *Q1 asks whether
  it's attractive; they should see the real name.*
- A favicon, also fixing the 404 on the fingerprinted favicon
  (step 1). *Small, visible on every tab.*
- Nav strip cut off on small screens (Tech debt, "Nav UI"). *Every
  page, every phone.*
- The browser suggesting old text in the message box (#22, the
  second one): `autocomplete="off"`. *A few minutes; odd-looking.*
- A clear message when someone types their username instead of their
  email at log-in (Known bugs). *Older friends will hit it.*
- "Show password" on password fields (Deferred follow-ups). *Same.*

**Their artist page and photos (Q1, Q3)**
- Work cards crop photos (#37): show the whole work. *Artists will be
  upset to see their own work cut in half.* Look at the home page
  artist banners (#35) in the same pass, only if it's cheap.
- Works not visible without scrolling on the artist page, especially
  on phones (Tech debt, last bullet). *Their shop is the page they'll
  look at most.*
- The Commissions tab says every artist takes commissions (#26).
  Hide the tab, or add only the yes/no field. *It's untrue for
  friends who don't, and Q5 asks whether they want it at all.* Motto,
  returns policy, studio visits: after.
- Full postal code shown on the artists list (#28): show only the
  first 3 characters everywhere, and fix the form's "visible to
  customers" label. *A friend's home block is visible to others.*
  The neighbourhood names: before the second round.

**Their shop: adding and deleting works (Q3)**
- Vendor dashboard's work table doesn't fit on a phone (#38). *The
  Edit / Archive links can't be seen held upright.*
- Archived works: hidden by default, a filter to see them, and a
  Restore button (#45, the minimal part of #16). *Today archiving
  can't be undone by the artist, so one wrong click loses a work.*
  "Unavailable / sold out" as a status: ask friends first (Q5).

**Onboarding (Q2)**
- A light pass on #46 only: remove the "Step: -1" debug line (audit
  C-13) and the commented-out button, decide what the "Payment" step
  says while payments aren't live, and a "Finish setting up your
  profile" panel on the dashboard for someone who stopped halfway.
  *Q2 is about the flow itself, so we want their reaction to it, not
  to leftovers.* The real rework comes after their feedback.

**Messages (Q4)**
- Sending a message marks one's own conversation unread (audit C-11;
  unread-badge code, so only with your OK). *Friends would report it
  as a bug in exactly the flow we want feedback on.*
- In a conversation, a line telling the buyer how to buy (Known bugs,
  last bullet). The product-picker panel for buyers: after, if
  friends ask for it.

**Payments: decide on paper, ask friends** (agreed 2026-12-11)
- Her direction: **card payment through the site is the normal way.**
  Cash or e-transfer at pick-up isn't encouraged: the site loses its
  fee, and the card is a minimal safety check (her terms require
  people to use their own card), which paying directly skips. It may
  happen now and then; that's acceptable, not something to build for.
  (Saving the artist the card fees is the one argument for it.)
- **A short payment plan doc**, before any code: which provider
  (likely Stripe Connect), when money is reserved and taken (a card
  reservation lapses after about a week, which clashes with a pick-up
  arranged later in the conversation), how the site's fee is collected,
  refunds and cancellations, what artists must provide to be paid
  (Stripe's identity and bank check), and what the artist checks at
  the door. Claude looks up the current Canadian details first
  (account types, fees, what artists must give, taxes).
  **Tax question, for an accountant:** who must collect GST and BC PST
  on a sale through the site, the artist or the site? Rules for online
  marketplaces may put that on the site when it handles the payment,
  and the answer may differ for direct payment (the "later" item on
  cash / e-transfer). Settle it before the payment design. *It shapes the
  order flow and onboarding we're building now. Her husband's warning:
  payments are a big chunk of work, so plan before building.*
- **Payment questions in the friends' feedback:** would a fee per sale
  be OK, and how much? Would you go through an identity and bank check
  to be paid by card? Would you want buyers to pay you directly instead,
  and how strongly? Screenshots of Stripe's sign-up pages make it
  concrete. *Their answers may change the plan before any code exists.*
  No pretend payment forms: people would type real card or bank
  details into them.

**Checks**
- One real Pixel or Samsung photo (Ultra HDR) uploaded on the preview
  (Deferred follow-ups; reword: since 2026-12-09 these open through
  the plain JPEG reader). *A friend's phone might be one.*
- Find out how long Fly keeps logs and how to search them; write it
  in `docs/deploy.md` (minimal part of the logging item, step 5).
  *A friend may report a problem days later.*
- Your own walk-through as a tester (step 2 of the re-planning; above).

---

## Before the second round (20–30 artists she doesn't know)

**After the first round, before the wipe**
- **Tester seeds** (decision 3): save each tester's profile, works and
  photos into a file that can bring a profile back as `:inactive`.
  Kept private (never in git: it holds real people's data), and only
  restored for someone who asked. Then wipe. *New item; it has to
  exist before the first round's data is wiped.*
- Work in the first round's feedback, including the walk-through
  findings sorted here.

**Admin and moderation** (decision 4; step 4, step 7, #1)
- Admin support tools: find / view / edit / restore any user, artist,
  work, order, review; suspend / remove / restore buttons for users;
  order tools; publish a work; restore a review (clears
  `removed_by_admin`); hard delete of a conversation with its orders.
- `/admin/flags` (reports) and `/admin/reviews`; notice to reporters;
  the `:subject_removed` flag status. *Strangers may report each other.*
- Restore button that silently does nothing (Deferred follow-ups).
- Admin can't save a half-finished profile (#46).
- Admin category form rework (#40).
- Tests for the admin pages (Deferred follow-ups).
- Suspended user's reviews and messages stay visible (S-8 commit B).

**Running the site** (step 5)
- **Database and photo backups:** finalize and set up regular
  scheduled backups of the database and of the photos on Tigris. Try
  restoring them and make sure it works; see how long and how
  complicated a restore is. Document how backups work and how to
  restore them: in an emergency, she is both the CEO and the
  developer, so it must be quick to do. *(Her item; moved here from
  "before launch": the second round's data belongs to strangers.)*
- Logging properly: easy to find, kept 30+ days, searchable, alerts;
  warnings reach the admin loudly. Tokens in request paths (S-18).
  *Strangers won't phone her when something breaks.*
- Health check and a deploy that keeps the old version running until
  the new one passes. *A broken deploy would hit 30 people at once.*
- Account security for every service (#36). *Cheap; can be done any
  evening.*
- Check what's inside the deployed image again; clean up dev leftovers
  (step 6: loose category pictures, `PageController`, loose images).

**Privacy and trust**
- A privacy policy and terms for testers: what we keep, where (Fly in
  San Jose, the mail service, logs), for how long, how to ask for
  deletion. *New item, not in NOTES; strangers are owed it.*
- Usernames compared case-insensitively ("Maren" vs "maren", S-18).
  *Impersonation among strangers.*
- `sobelow` + `mix deps.audit` in precommit (S-17); `rel="noopener"`
  on message links (S-18). *Cheap.*

**Payments in test mode** (if the plan chooses Stripe)
- Stripe's free test mode: testers click through the real artist
  sign-up (Stripe's own pages) and the real checkout with Stripe's test
  card numbers. Nothing is charged, they see exactly what real users
  would, and the work is the first step of the real integration, not
  thrown away. *Feedback on how annoying it is, from people who don't
  know us.*

**Likely reworks** (confirm after the first round's feedback)
- Onboarding rework, full (#46, with "Nullable bio/medium").
- Vendor tools pass: product statuses, featured works (#16, #23);
  sales page with reviews and stats (#12).
- Form recovery after a dropped connection: review stars, pick-up
  form, new-collection modal, a message when picked photos are lost,
  then all forms (Deferred follow-ups). *Until then: no deploys while
  testers are using the site.*
- Logging in from the artist page doesn't come back to it (Deferred
  follow-ups).
- Postal code → neighbourhood names (#28).
- Artists list cards per row on big screens (#27).
- Help for photos that are too large (#33); rotate photos (#32), if
  testers' photos show the need.
- New artist fields: motto, returns policy, studio visits (#26), and
  commissions (Deferred follow-ups), if testers want them.

---

## Before public launch

- A system for ranking artists based on popularity. Hopefully we can find something out of the box at this stage. 
- For each user we need to display when they last logged in their account. The point for these two features is to set up some sort of self regultion on this site. We are bound to have people who will set up an ugly nearly empty shop and will never respond to messages. We need a way to rank them down and alert buyers.
- Real payments, from the plan doc and the test-mode round (#3, #4,
  Known limitations): live mode, payouts to artists, refunds,
  disputes, the site's fee. *A big chunk: start early in this stage.*
- User anonymization, "forget me" (#9). *Law.*
- Thorough security audit, incl. a human reviewer (#21).
- Content-Security-Policy (S-13); session cookie encryption (S-18).
- Self-dealing: contexts don't stop a vendor ordering from themselves
  (S-18). *Route to fake reviews.*
- "Request to buy" pressed twice at once can make two orders (C-6
  notes).
- A work should always have a category (Deferred follow-ups).
- Rebuilding the Docker image regularly for libvips security fixes.
- Remove the dev-only "hard delete a conversation" tool (step 7).
- Periodic clean-up of photo files no row points to (#42).
- Remove the sample profiles (`remove_sample_data`,
  `check_before_launch`, `docs/deploy.md` §10) and the site password.
- Buyers' purchase history (#11; check what's missing, a buyer order
  list exists).
- Home page: featured work picked by admin (#30, incl. the credit for
  a non-active artist), better "New works" (#31), artist banners
  (#35) if not done.
- Docs that no longer match the code (C-14). *Whenever nearby.*

---

## Later (after launch, or when needed)

- **Cash or e-transfer as a payment option** (added 2026-12-11):
  explore letting buyers pay the artist directly, with the artist then
  sending the site its fee. It would save artists the card fees. To find
  out: whether it changes anything for GST/PST (see the tax question in
  the payment plan doc, first round).
- Delivery (#7, Known limitations). Multi-item cart (#6).
- Follow artists (#25); smart search (#7a); better "You may also
  like" (#29); phone app (#22).
- Photo processing at scale: job queue, more machines (#34).
- Clustering, before a second Fly Machine (Tech debt).
- A PubSub pass so open pages don't go stale; broadcast when a message
  is deleted (Tech debt, Deferred follow-ups).
- Archived conversations: three related gaps, unreachable until an
  admin conversations screen exists (Deferred follow-ups).
- Efficiency: queries per page and home page, unbounded lists, search
  indexes, ILIKE wildcards (audit E-2, E-3, E-4; Deferred follow-ups).
- Product `status_changed_at`; the flag-cleanup race; FK cascades for
  products (Deferred follow-ups, Tech debt).
- Dead code: `filter_artists_by_area/1`, `filter_artists_by_medium/1`,
  the unused functions in audit C-13, the `spy` plug in the router.
  *Cheap; delete when nearby.*
- Test audit (#19), alongside the other work.
- Postgres 17 → 18, unless done with the database start-over.
- Check new phones' photo sizes once a year (#33).
- `/vendor` link reloads the whole page (crosses `live_session`s).
- Unread badge rework: only when you ask.

---

## Stale: already done, or no longer true (delete from NOTES)

- #13, #17, #18, #24, #39, #43, #44: done.
- "Upload storage is dev-only" (Known limitations): Tigris is live.
- "Two admin-status-dropdown cascade gaps": both now go through
  `change_status/2` (audit C-14). To confirm, then delete.
- "`deactivate_artist/1` ... stale struct" (Tech debt): fixed in S-8
  commit A; `restore_product/1` probably fixed by the Products scope
  change. To confirm.
- "Test emails reach the LiveView" (Tech debt): fixed with C-3.
- "`conversations_fixtures.ex` is stale": the file no longer exists.
- Step 5's "rate limit on photo uploads": done in S-6.
- #9's "make User `status` actually work": done in S-8.
- Audit S-15 (public pages assume a logged-in user): done 2026-11-30.
- Audit E-1 (photo slot held while uploading): probably done with 3a
  / 3b. To confirm.
- `old_products.ex` (audit C-13): already gone.
- Step 8 of "Vendor/admin polish": the owner's preview exists. To
  confirm, then delete.
- Not a to-do, just reference to keep: Tailwind re-signing, keeping
  Elixir/Erlang current, S-14 (WebSocket and the site password).
- `erl_crash.dump` in the project folder (S-18): just delete it.
