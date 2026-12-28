# Notes / Backlog

A running, lightweight list of things to come back to — bugs, deferred
work, design decisions made but not yet built. Not a spec, not a plan doc
(see `docs/plans/` for those) — just a shared punch list so nothing gets
lost between sessions. Delete a bullet once it's actually done or no
longer relevant; no need to keep history here (git history covers that).

## Order of work (agreed 2026-12-17)

Three test rounds, then launch. Feedback from each round is worked in
before the next.

1. **First round, early to mid March 2027:** ~10 friends and family in
   Victoria, behind the site password, mostly trying the artist side.
2. **Second round, late April to early May:** 20–30 artists she doesn't
   know personally. Close to a trial launch, but not public.
3. **Public launch, June.**

**Checkpoint at the end of January 2027:** if behind, cut from the
cosmetic items of the first round, never the blockers. The first
round's list is long on purpose: unpaid testers who are doing her a
favour should see something fairly ready.

Why each item sits where it does, her decisions of 2026-12-10, and
which walk-through note ("W6") each UI item came from:
`docs/plans/2026-12-09-first-test-round-triage.md`. The old order of
work (2026-09-25 to 2026-12-17), with the details of some open items:
`docs/plans/2026-09-25-old-order-of-work.md` ("step 5" in an older
bullet means a step there). The how and why for items that need more
than one line: "Details", after the order of work.

**What the first round should tell us** (Q1–Q5 below):
1. Would a typical artist in this town like the site? Easy to use?
   Attractive? Anything annoying or obviously ugly?
2. How they find **onboarding**.
3. How they find **their shop**: adding and deleting works.
4. How intuitive the **messages flow** is (the order's conversation
   thread).
5. **Is something missing, or not wanted?** Commissions? Their other
   events or projects? Videos?

**Design principles (all rounds):** many artists will be over 60, a
good share over 50, likely most over 40. Intuitive and easy over
flashy: comfortable text size and contrast, large click targets,
buttons labelled with words (not icon-only), nothing that only works
on hover, familiar patterns, few steps, clear confirmations. Keep the
site lightweight: DaisyUI + Tailwind, minimal JS.

Debt is paid as we go: clean up the area being worked on. The test
audit (#19) runs alongside: in each pass, look at that area's tests.

### First round, in this order

**1. Mail and the domain** (they unblock registration and onboarding,
which she wants to try as soon as possible)
- **Real mail from `localpalette.ca`** (#2, #10: today nobody
  can sign up on the preview). Decided 2026-12-17, two parts:
  **Google Workspace** (new account, one paid user, free aliases) for
  the mailbox people read and answer; **Postmark** (or a similar
  transactional service) for the mail the site sends, through its web
  API (`config/prod.exs` already uses `Swoosh.ApiClient.Req`), not
  through Google's SMTP. The domain is registered at **GoDaddy**; DNS
  records go there. Google Workspace set up and checked 2026-12-17
  (SPF, DKIM, DMARC pass); runbook and what's left in `docs/mail.md`.
  Both services need DNS
  records (SPF, DKIM, DMARC, so mail doesn't land in spam); the sender
  address (e.g. `hello@localpalette.ca`) and a real mailbox for it so
  testers can write back. Test registration, log-in links, email
  change and the review emails with real inboxes. Step by step, written
  into `docs/deploy.md`.
- **The site on `localpalette.ca`:** decided 2026-12-18, the bare
  domain (the same app goes public in June). DNS at GoDaddy, Fly's
  certificates for it and `www.`, and the redirect of `www.` and the
  fly.dev address (`Plugs.CanonicalHost`, a permanent 301, her choice)
  done 2026-12-18; `docs/deploy.md` §4.7. Photos from
  `photos.localpalette.ca` (#41) done the same day
  (`docs/tigris.md` §3.6). To do: ask the friend with Malwarebytes
  whether photos show now.

**2. The bugs**
- **On the iPhone, logging in or out brings back the site password
  prompt** (W5, W10). The site password is the browser's own box
  (basic auth), which our log-out shouldn't touch; iPhone Safari seems
  to forget it. To investigate. 2026-12-19: every refused request is
  now logged ("Site password asked: ..." in `Plugs.SitePassword`:
  path, whether a password was sent, where from, device), to find the
  cause before choosing a fix (her choice; the other option was our
  own password page with a cookie instead of the browser's box).
  Remove or keep the log line once settled. Same day, after deploying
  it: not reproduced (she logged in and out on the iPhone several
  times). Kept open, with the log line, in case it comes back.
  It came back 2026-12-21 ~5:40 pm local (after logging in on the
  phone), but the line had scrolled out of `fly logs` and the
  fly-metrics.net log search failed (502, "Error on multisearch").
  Parked 2026-12-22 (her choice). Next time: run `fly logs` within a
  few minutes, before the line scrolls away.

**3. Header and phone layout** (they change every page, so they come
before the page-by-page work)
- **A leaner header on the phone** (W1, W6, W8): today the logo, search
  and two menu rows take ~40% of the screen. Name under the logo,
  search next to it with a magnifying-glass icon, a menu button at the
  top right for the account links (maybe categories too). Consider a
  menu that stays while scrolling. Fixes the nav strip cut off on small
  screens.
  **Decided 2026-12-22** (mockup `docs/design/mockups/phone-header.html`,
  option A6): on phones one row, sticky: logo (40 px, no name), a
  search box ("Search art"), then a person icon with "Account" under it
  ("Log in" for visitors) and a "Menu" icon with its word. The category
  strip stays under it, slides away only while scrolling down, comes
  back on scrolling up. The Menu opens with the categories at the top,
  then About us · Artists · Account · Your shop (Offer art for
  non-artists) · Orders · Messages · Admin; visitors get Log in and
  Register first. A dot on Menu when something inside has one.
  Desktop unchanged for now (her tweaks come later). Replaces the
  "no drop-down menus" rule of Phase D, on phones only.
- **Menu order** (W1): About us · Artists · Account · Your shop ·
  Orders · Messages · Admin (when admin). On the phone, "All
  categories" starts at the left edge.
- **One consistent font scale** in the design system (W1): menus are
  small next to the hero text; headings and their "see all" links
  differ, but not enough to look meant.
  **Decided 2026-12-22:** on phones two text sizes, 17 px for
  everything read or tapped (Apple's default) and 14 px for small
  things, headings clearly above (about 22 and 30). Replaces the
  15 / 14 of 2026-10-22. Named sizes in `app.css`; pages use only
  those. Header first, then page by page with screenshots.
- **Logo polish and the favicon**, with the designer (W1); also fixes
  the 404 on the fingerprinted favicon. Chosen 2026-12-27: the curled
  seal on a round palette (`priv/static/images/site/seal-transparent.png`,
  shown as the trimmed copy), 88px on the desktop, 40px on the phone.
  Versions still to ask the designer for (heavier outline for small
  sizes, favicon, ...) are in the doc "LocalPalette logo: versions
  needed": https://claude.ai/artifact/UZbgiBPb5HjuyDieK1pqSR
- **Tables become small cards on the phone** (W6, W8, #38): the
  dashboard's works table (its Edit / Archive links can't be seen held
  upright; also misaligned on the desktop), the sales table, the
  buyer's orders list.
- **Two per row on the phone** on every list of works, categories and
  artists (W3).
- **Work cards crop photos** (#37): show the whole work. The home
  page's artist banners (#35) in the same pass, only if cheap.

**4. Page by page**

*The dashboard (Q3)*
- **A top level** (W6, W8): first a choice of sections (profile,
  announcement, works and collections, sales, reviews), so sales
  aren't hidden under 40 works; the red dot for a new sale leads
  straight to it. A simple version now; sales and review summaries
  (#12) before the second round.
- **"All works" and "Collections" as two sections** (W6), instead of
  only works grouped by collection.
- **A status filter** (#45, W6): available and draft by default;
  archived, unavailable etc. on choice.
- **A Restore button for archived works**, and a way to change a work's
  status, e.g. a column in the table (#45, the minimal part of #16;
  W6). Today archiving can't be undone by the artist. "Unavailable /
  sold out" as a status: ask friends first (Q5).
- Deleting a collection moves its works into the default collection:
  the button's confirmation could say so (W6).

*Onboarding (Q2)* (the light pass on #46; the full rework comes after
the friends' feedback)
- Remove the "Step: -1" debug line and the commented-out button
  (audit C-13).
- **Step 1 in two visual parts** (W4): public information, and
  information never shown (for registration, taxes and safety), with a
  short explanation: the terms require truthful information, no one
  else's name, and tax papers will be issued for this name and
  address. The tax wording waits for the accountant's answer.
- **Step 3 ("Payment")** says plainly what will come there (W4), e.g.
  "Here you'll set up how you get paid. Not available yet during the
  test." Never "you will enter your bank account here": with Stripe the
  bank details go into Stripe's own page.
- "Save Artist" → "Save artist profile" (W4).
- A "Finish setting up your profile" panel on the dashboard for someone
  who stopped halfway.

*The new-work form (Q3)* (W7)
- Show that the price is in Canadian dollars.
- Explain the difference between Description and Details.
- Show the character limits for title, description and details.
- "What do these buttons do" on the same line as the buttons.

*Messages and orders (Q4)* (W8)
- **The conversation's title** looks like one's own name: "Conversation
  with <name>", the name linking to their profile.
- **Who did what:** order-event bubbles ("Buyer requested", "Vendor
  cancelled", "Pick-up scheduled") have one rounded and one square
  side and a third colour, so it's unclear who did it. Her idea: the
  bubble colour of the person who caused it, plus a mark that it's an
  order event (e.g. the side line). The pick-up message should read as
  sent by the vendor.
- **Messages from LocalPalette need a date and time** (2026-12-21).
  Today only the chat bubbles show one; the banners don't (the
  messages from the site in the system inbox, and the order events in
  an order's conversation, both drawn in `ConversationLive.Show` without
  `format_message_time/1`). Goes well with "Who did what" above.
- **The open-orders panel on the phone** looks like part of the
  conversation.
- **A line telling the buyer how to buy.** The buyer's own
  panel for adding works: before the second round.
- **The pick-up time can be typed**, not only picked.
- **The complete-purchase page:** wording that can't be clicked by
  accident, e.g. "Only press this if you have the work and are sure
  you're buying it."
- **Review labels:** "Review this buyer" / "Review <name>", and "What
  <name> says about you".
- The order page on the phone is narrow and long.

*The home page* (W1)
- Replace the stock photos that carry watermarks (a paid Shutterstock
  account); check the sample works' photos too.
- Artist cards clickable anywhere, not only "Visit page".
- "Show all categories" → "All categories", "See all artists" → "All
  artists"; on the phone maybe just "All", or the link under the cards.
- Reword "How it works": it doesn't describe what really happens.
- Write a short "About us" (it leads nowhere today).
- Footer: one link instead of "Terms of Use" and "User agreement"; the
  real text comes with the privacy policy (second round).
- Categories on the phone: scroll sideways like Popular artists?

*The lists of works, categories and artists* (W2, W3)
- Less space above the works on a category's works list: drop "Back to
  categories", a smaller title, a compact search form that can fold
  away. On the phone a whole screen comes before the first work.

*The artist page (Q1, Q3)*
- **Works not visible without scrolling**, especially on the phone.
- **The Commissions tab** says every artist takes commissions (#26).
  For now: hide it, or add only a yes/no field. Her direction: an
  onboarding step asking what the tab should say; billing commissions
  through the site much later.
- **Only the first 3 characters of the postal code** everywhere (#28;
  the artists list shows the full code), and fix the form's "visible to
  customers" label. Neighbourhood names: second round.

*Log-in*
- "Show password" on every password field.

**5. Logging and the minimal admin pages**
- **Basic but real logging** (W11; the full list of needs is in step 5
  of the old order of work). Friends will report "I clicked something
  and something strange happened"; she needs to (A) know quickly that
  something happened and how serious it is, (B) see what that person
  did, in a web page rather than the command line, (C) put it right
  with little disruption. For the first round: a hosted log and error
  service (paying is fine), alert emails, ids on the log lines so "what
  did user 12 do on Tuesday" is one search, and a written recipe for
  each of A, B, C in `docs/deploy.md`. Lots of explanation, step by
  step.
- **Minimal admin pages** (W12): bare tables like today's admin pages,
  to
  - see reviews, flagged ones first, and clear the flag or remove the
    review;
  - see all user accounts and suspend / restore one (the functions
    exist; the page passes the returned tokens to
    `UserAuth.disconnect_sessions/1`, as the console commands do);
  - see reports about buyers and vendors, and clear the report or
    suspend the account.

**6. Last, just before the round**
- **About 10 sample profiles, clearly marked as not real** (decision
  2): pick and polish ~10 of the 13; a visible "Sample artist, not a
  real person" mark on their page, cards and works (probably an
  `is_sample` field); random passwords (audit S-18: today anyone with
  the site password could log in as one). To settle: can testers
  message or order from a sample artist (best: no, with a plain
  sentence saying why)?
- **Two real profiles:** hers and probably her daughter's, made with
  real accounts, unmarked. Her studio comes out of the sample data
  (`anna.demo@example.com`, linked to the admin account). Real
  profiles aren't wiped with the testers' data, nor removed with the
  samples at launch.
- **Start the preview's database over** with the new sample data, and
  empty both photo buckets with it (#42). The moment to move to
  Postgres 18 and to check the database user isn't a
  superuser (audit S-16). To decide: worth it, or just
  `remove_sample_data` + the new samples.
- **The home page's featured work** set to a real one
  (`HOME_HERO_PRODUCT_ID`, #30), after the database changes.
- **Keep one Fly Machine always running** (`min_machines_running = 1`,
  audit E-5): otherwise every first visit waits for the server to
  start, and photo processing starts slow.
- **Bring all dependencies up to date.** Her wish: this should become
  automatic and regular, with a reminder to the admin when a crucial
  update is out or something hasn't been updated for a while (see also
  keeping libvips current, before launch).
- **One real Pixel or Samsung photo** (Ultra HDR) uploaded on the
  preview.
- **A `pg_dump` of the preview** before the round and at its end.
- **The note for friends:** it's a test; their data is wiped afterwards
  unless they ask to keep it (decision 3); no real pick-up addresses
  unless they want to. With the questions: Q1–Q5, the payment
  questions (below), and:
  - Is the list of conversations clear? (W8)
  - Two red dots for a buyer after buying (Messages and Orders): is one
    enough? (W8; unread-badge code, only with her OK.)

### In parallel (long lead, so June stays reachable)

- **The accountant's GST/PST answer**, ideally in January: who must
  collect GST and BC PST on a sale through the site, the artist or the
  site? Rules for online marketplaces may put it on the site when it
  handles the payment, and the answer may differ for direct payment.
  It shapes the payment plan and onboarding's step 1 wording.
- **A short payment plan doc, before any code** (#3; direction agreed
  2026-12-11: card payment through the site, likely Stripe Connect;
  cash or e-transfer not encouraged or built for). Which provider; when
  money is reserved and taken (a card reservation lapses after about a
  week, which clashes with a pick-up arranged later; unconfirmed
  requests expire after 7 days, see the second round); how the site's
  fee is collected; refunds and cancellations, including her idea of a
  short **undo for the vendor** (W8: roll a sale back within an hour or
  up to 12 hours, the card fee paid by the buyer, before GST/PST is
  passed on); what artists must provide to be paid; what the artist
  checks at the door. Claude looks up the current Canadian details
  first. Ready before the first round, for the friends' questions.
- **Payment questions for the friends:** would a fee per sale be OK,
  and how much? Would you go through an identity and bank check to be
  paid by card? Would you want buyers to pay you directly instead, and
  how strongly? Screenshots of Stripe's sign-up pages make it concrete.
  No pretend payment forms: people would type real card or bank
  details into them.
- **Stripe test mode** starts while the first round is running; the
  second round needs it.
- **Book an experienced developer for the security review** (spring),
  and perhaps a lawyer for the terms and privacy policy.

### Second round (20–30 artists she doesn't know)

**After the first round, before the wipe**
- **Tester seeds** (decision 3): save each tester's profile, works and
  photos into a file that can bring a profile back as `:inactive`.
  Private (never in git: real people's data), restored only for
  someone who asks. Then wipe.
- Work in the first round's feedback.

**Admin and moderation** (#1; details below, and in step 4 of
the old order of work). Her note: the admin is one person who also does everything else
for the site and the company, so the tools must be complete and
intuitive: see / block / unblock accounts, see the flags on reviews,
works and users and quickly clear them or block, see a list of
transactions in case of disputes, fraud, or a breach of accounts or
payments.
- Find / view / edit / restore any user, artist, work, order, review;
  order tools (cancel an order, remove an item); publish a work (the
  admin forms can't today); restore a review (clears
  `removed_by_admin`); hard delete of a conversation with its orders.
- `/admin/flags` and `/admin/reviews` in full; a notice to reporters;
  the `:subject_removed` flag status.
- **Reporting or reviewing someone without a completed order** (W8):
  rudeness, no answer, idle contact. Today vendors can report a buyer
  who wrote to them, anyone can report an artist, and reviews need a
  completed order. To decide: reports only, or also reviews without an
  order.
- The restore button that silently does nothing.
- The admin can't save a half-finished profile (#46).
- The admin category form rework (#40).
- Tests for the admin pages.
- A suspended user's reviews and messages stay visible (audit S-8
  commit B).

**Running the site** (details in step 5 of the old order of work)
- **Database and photo backups** on a schedule, a restore tried and
  timed, and a short emergency recipe: she is both the CEO and the
  developer, so it must be quick to do.
- **Logging in full:** kept 30+ days, searchable, alerts tuned;
  **warnings reach the admin loudly**, not only errors; tokens in
  request paths (S-18).
- **A health check, and a deploy that keeps the old version running**
  until the new one passes.
- **Account security for every service** (#36).
- Check what's inside the deployed image again; clean up dev leftovers
  (step 6 of the old order of work: loose category pictures,
  `PageController`, loose images).

**Privacy and trust**
- **A privacy policy and terms** for testers: what we keep, where (Fly
  in San Jose, the mail service, logs), for how long, how to ask for
  deletion. The footer link from the first round gets its text.
- **Year of birth and "I certify I'm at least 19"** in onboarding;
  minors' shops run by a guardian (W4).
- Usernames compared case-insensitively ("Maren" vs "maren", S-18).
- `sobelow` + `mix deps.audit` in precommit (S-17); `rel="noopener"`
  on message links (S-18).

**Requests expire after 7 days** (decided 2026-12-21). Today a
request the vendor never confirms stays open forever: nothing runs on
a timer (the only automatic cancels are when an account is closed).
It holds no work back, but the buyer gets no answer, it stays under
"Open orders", and works asked for later in that conversation go into
it. To do: a daily check (the app's first scheduled job) that cancels
`:requested` orders older than 7 days, with a message from
LocalPalette in the order's conversation, through the usual
`Orders` path (scope-free like `cancel_open_orders_of_artist/2`, and
`with_locked_order/4`). Perhaps a reminder to the vendor after 3 days.
It matters much more once a request checks or reserves the card: the
reservation must be released when the request lapses, and a card hold
itself lapses after about a week (see the payment plan doc item).

**Payments in test mode** (if the plan chooses Stripe): testers click
through Stripe's real artist sign-up and checkout with its test card
numbers. Nothing is charged, and the work is the first step of the
real integration.

**Ranking and reputation** (her items, moved up from "Before public
launch" on 2026-12-19: she sees them as the main way to keep poor
work and unreliable vendors from taking over, so they come before
the second round; details below)
- **Ranking by reviews:** works and artists ranked by their stars
  (and perhaps by sales), used for the order in search, lists and on
  the home page. Shops that are nearly empty or never answer are
  ranked down.
- **For each artist, visibly:** average time to answer messages, and
  when they were last on the site (W9).
- **For each buyer, visibly:** their stars from artists' reviews
  follow them, so a vendor sees them before accepting an order.
- **Self-dealing:** nothing stops a vendor ordering from themselves
  (S-18), a route to fake reviews; moved up from "Before public
  launch" on 2026-12-19, since stars will decide the ranking.

**Buyers and vendors**
- **The buyer's panel to add works from the chat** (W8), like the
  vendor's, plus a search box in both panels for artists with dozens
  of works.
- **A reminder of a scheduled pick-up** shown somewhere (W8, low
  priority).
- **One's own reviews in one place**, and a clearer way to edit them
  (W8; not urgent).
- **Mediums:** keep free text, or a fixed list that helps search? (W4)
  The friends' mediums will show what people type.
- **Artists choose their banner and round photo** (W1, #35).
- **How-tos and videos** for buying and selling, linked from About us
  and "How it works" (W1).
- A search box on the categories page on the phone, if categories grow
  (W3).

**Likely reworks** (confirm after the first round's feedback)
- Onboarding rework, full (#46, with "Nullable bio/medium").
- Vendor tools: product statuses, featured works (#16, #23); the sales
  page with reviews and stats (#12).
- Form recovery after a dropped connection.
  Until then: no deploys while testers are using the site.
- Logging in from the artist page doesn't come back to it (Deferred
  follow-ups).
- Postal code → neighbourhood names (#28).
- Artists list cards per row on big screens (#27).
- Help for photos that are too large (#33); rotate photos (#32), if
  testers' photos show the need.
- New artist fields: motto, returns policy, studio visits (#26), and
  commissions, if testers want them.

### Before public launch

- **Real payments** (#3, #4), from the plan doc and the test-mode
  round: live mode, payouts to artists, refunds and the vendor's undo,
  disputes, the site's fee. A big chunk: start early in this stage.
- User anonymization, "forget me" (#9).
- A thorough security audit, including a human reviewer (#21).
- Content-Security-Policy (S-13); session cookie encryption (S-18).
- "Request to buy" pressed twice at once can make two orders (C-6
  notes).
- A work should always have a category.
- **Keep libvips and its libraries current:** rebuild the Docker image
  regularly and soon after an advisory; decide how we hear about them
  (step 5 of the old order of work).
- Remove the dev-only "hard delete a conversation" tool (step 7 of the
  old order of work).
- Periodic clean-up of photo files no row points to (#42).
- Remove the sample profiles (`remove_sample_data`,
  `check_before_launch`, `docs/deploy.md` §10) and the site password.
- Buyers' purchase history (#11; check what's missing, a buyer order
  list exists).
- Home page: featured work picked by an admin (#30, including the
  credit for a non-active artist), better "New works" (#31).
- Docs that no longer match the code (C-14), whenever nearby.

### Later (after launch, or when needed)

- Cash or e-transfer as a payment option, the artist then sending the
  site its fee (saves artists the card fees; check the GST/PST side).
- Delivery (#7). Multi-item cart (#6).
- Billing commissions through the site.
- Follow artists (#25); smart search (#7a); better "You may also like"
  (#29); a phone app (#22).
- Photo processing at scale: job queue, more machines (#34).
- Clustering, before a second Fly Machine.
- A PubSub pass so open pages don't go stale; broadcast when a message
  is deleted.
- Archived conversations: three related gaps, unreachable until an
  admin conversations screen exists.
- Efficiency: queries per page and on the home page, unbounded lists,
  search indexes, ILIKE wildcards (audit E-2, E-3, E-4; Deferred
  follow-ups).
- Product `status_changed_at`; the flag-cleanup race; FK cascades for
  products.
- Dead code: `filter_artists_by_area/1`, `filter_artists_by_medium/1`,
  the unused functions in audit C-13, the `spy` plug in the router.
  Delete when nearby.
- Postgres 17 → 18, unless done with the database start-over.
- Check new phones' photo sizes once a year (#33).
- The `/vendor` link reloads the whole page (it crosses
  `live_session`s).

## Details

The how and why for items in the order of work that need more than
their one line, grouped the same way. Numbers (#38) are the old item
numbers, kept so links from older docs still work. Items with nothing
more to say have no entry here. Once an item is done, delete it here
and in the order of work (git history keeps it). A new bug or idea
goes straight into the order of work, in the round where it belongs.

### First round

**1. Mail and the domain**
- **Testing real mail (#10):** check that registration, log-in links,
  email change and the review requests really arrive. Gmail `+`
  aliases (`name+buyer1@gmail.com`) give unlimited test addresses.
  Email change exists (`/users/settings`, from `phx.gen.auth`) and
  only needs a check and an easier place to find it.
  2026-12-19 (after Postmark's approval): registration with an outside
  address, log-in and password change worked. Email change worked too,
  but looked broken: its link needs one to be logged in, and said only
  "You must log in". Now the log-in page and the email say to log in
  with the current address first. Still to check: review requests,
  a non-Gmail address, replies reaching hello@.
- **Which mails the site sends (#2):** today log-in and email-change
  mails (`UserNotifier`) and review requests (`ReviewNotifier`). An
  older idea: mail the buyer when the vendor schedules the pick-up.
  Decide with real mail whether it's wanted. The texts were rewritten
  2026-12-18 (greeting by username, how long the link works, the
  signature `Mailer.signature/0` that invites replies).

**2. The bugs**
- **Username typed instead of email at log-in** (found 2026-11-04 on
  the preview): several failed tries, no message seen. Check whether
  the browser's own `type="email"` check blocks the submit with a
  small, easy-to-miss popup, or whether the "Invalid email or
  password" flash (`UserSessionController`) doesn't show. Fix: a clear
  message right under the field, e.g. "Please enter your email
  address, not your username."

**3. Header and phone layout**
- **The nav strip** also needs a JS scroll listener for its arrows to
  show (old Tech debt note).
- **#37 Work cards crop photos.** The card picture box is a fixed
  landscape 4:3 (`.artwork-card-pic` in `assets/css/app.css`,
  `aspect-ratio: 4 / 3` + `object-fit: cover`), so a portrait photo
  loses almost half its height. Her leaning: scale the whole image to
  fit. Options, to compare with screenshots: `object-fit: contain` in
  the same box with a calm background around the photo (simplest;
  portrait works look small); a box that follows each photo's shape
  (cards of different heights, a "masonry" grid); a square box +
  `contain` as a middle way; later, the artist chooses the crop. The
  same `object-cover` is used in smaller places (artist cards'
  three-work strip, order and conversation thumbnails): worth a look
  in the same pass.

**4. Page by page**
- **#16 The vendor tools** (the minimal part now, the rest in the
  second round). Today there is no way back: deactivating a profile
  moves every `:available` work to `:unavailable`
  (`Artists.deactivate_artist/1`), reactivating doesn't restore them,
  and `Products.restore_product/2` has no vendor button (and needs the
  artist `:active`, so it can't work for a profile still in preview).
  The product form's Save draft / Preview / Publish and the owner's
  preview (`/products/:id?preview=1`, `/artists/:id?preview=1`) exist
  since image storage step 2a; the full pass replaces them with
  artists switching each work between draft, available, unavailable
  and archived from the dashboard. Her question for friends:
  "unavailable" as a "sold out, more coming" status, shown in the shop
  but not for sale?
- **The artist page: works not visible without scrolling.** On the
  desktop about 2/3 of the first row shows; on the phone none at all.
  Her ideas: a panel that folds away the filters, reviews, delivery
  info and categories (though that information matters too); at least
  on the phone, a much smaller header; on the desktop, all that
  information in one thin line.
- **#26 The Commissions tab** shows the same fixed "takes commissions"
  text for every artist (decided 2026-10-19 as a stand-in). Her
  direction: an onboarding step asking what the tab should say.
- **#28 Postal codes.** Artists enter a full postal code
  (`area_code`), which can narrow down to one block. The artist page
  header already shows only the first 3 characters ("V8V ·
  Victoria"); the artists list cards (`ArtistLive.Index`) and its
  "Neighborhood" sort still show the full code, and the vendor profile
  form's label says "visible to customers", with a full code as its
  example. Second round: a small module mapping the first 3 characters
  to a Victoria neighbourhood name ("Fernwood · Victoria").
- **"Show password":** a plainly labelled checkbox or button with words
  ("Show password"), not just an eye icon, on log-in, registration,
  settings (new password) and reset. A small JS hook toggling the
  input's `type` between `password` and `text`; off by default.

**6. Last, just before the round**
- **#42, starting the database over:** every photo in the buckets then
  belongs to the old database, so empty both buckets at the same time
  (or destroy and re-create them): `docs/deploy.md` §8, "Starting the
  database over". Removing just the sample data needs nothing extra:
  `Release.remove_sample_data/0` deletes their photos too.
- **Postgres 17 → 18.** Mac: Postgres.app 2.8.5 with only 17.6. Back
  up the dev database with `pg_dump` (hand-made data, ~10 MB; keep a
  second copy), install the Postgres.app download with several
  versions, add an 18 server, create `artsy_neighbor_dev`, restore,
  run the tests, keep the 17 server stopped for a few weeks (~30–45
  min). Server: create the new database on `flyio/postgres-flex:18`
  during the start-over (`docs/deploy.md` §4.4 with the tag changed to
  18). `pg_dump` backs up servers of its own version or older, so a
  Mac on 18 can still back up a 17 server. Meanwhile, update
  Postgres.app for minor releases, and the Fly database with
  `fly image update -a <app>-db` (restarts it briefly; not yet tried).
- **#30 The home page's featured work.** The picture and its alt text
  are in `config/config.exs` (`:home_hero`); the work's id per
  environment (86 in `dev.exs`; on Fly the `HOME_HERO_PRODUCT_ID`
  environment variable, read in `runtime.exs`; without it the picture
  has no credit or link). After a reseed of dev, check that 86 is
  still Protectress. Still open (with the admin page, before launch):
  `get_hero_work/1` doesn't check the artist's status, so a removed or
  inactive artist would still be credited.
- **Dependencies:** the Mac (Homebrew) and the `Dockerfile` must use
  the same Elixir and Erlang versions; check both when updating.
  `mix hex.outdated` lists library updates; Docker Hub's
  `hexpm/elixir` tags list the images.
- **A real Ultra HDR photo** (newer Pixel and Samsung phones): opened
  by the plain JPEG reader since 2026-12-09 (`uhdrload` is left out),
  on the Mac and on Fly alike. The test photo was made by libvips, not
  by a phone. Upload one real one on the preview and check that it's
  accepted and its colours look right. Never commit it: it carries the
  GPS location.

### Second round

**Admin and moderation (#1)**
- Her note: the admin pages today are a rough draft, inconvenient for
  even a small number of users. Needed: comfortable pages to moderate
  vendors, buyers, reviews and works, and to resolve reports. Whether
  conversations need moderating, and how, is still open.
- **A decision already made, not yet built:** `Flag` needs a new
  status (e.g. `:subject_removed`, not `:dismissed`/`:removed`) for
  when a reported review is deleted by its own writer before an admin
  acts on the report.
- **Reports today:** buyers and vendors can report a vendor, work or
  buyer at `/flag/:subject_type/:subject_id` (`FlagLive.New`;
  `Reviews.resolve_subject/2`, `Reviews.create_flag/1`). Artist
  reviews are public on the Shop tab, each with "Report this review";
  product and buyer reviews aren't public, so they have no report
  links yet. Reports are only stored.
- **An `/admin/conversations` page** belongs here too, to call
  `Conversations.soft_delete_conversation/1` / `restore_conversation/1`
  (see the archived-conversation gaps under Later).
- **The restore button that does nothing:** the admin artist and
  product lists show Restore for any status other than `:active` /
  `:available`, but `restore_artist/1` / `restore_product/2` only
  handle `:removed` / `:archived`. On an `:inactive` artist or
  `:unavailable` work it does nothing and still says "restored".
- **No admin page tests anywhere:** there's no `log_in_admin` test
  helper or admin fixture yet.
- **#40 The admin category form** predates the current conventions.
  Its picture ("Main img") is a text box for a typed path, not an
  upload: the only photo field that skips `PhotoUploads`, and the form
  puts the typed path straight in `src=` (`admin_category_live/form.ex`
  ~line 27–30; the `image_display_test` guard doesn't catch it). Rework
  it like the other photo forms, and review the rest (slug by hand,
  layout, wording). Until then, leave "Main img" empty.

**Running the site**
- **#36 Account security for every service.** Fly has no spending cap
  and no billing alerts (checked 2026-11-14), so the real protection
  is the accounts:
  - **GitHub** (Fly signs in through it, so it's the real door):
    two-factor with a passkey or authenticator app, not SMS; a unique
    password; recovery codes saved.
  - **Fly:** its own two-factor if offered for GitHub logins; review
    `fly tokens list`; GitHub Actions gets a deploy token for one app
    only, never an account-wide token.
  - **Card:** a separate (virtual) card with a low limit for online
    services, so its limit is the only hard ceiling.
  - **Bill check:** glance at the Fly dashboard's month-to-date bill
    weekly (~US$9–11/month expected).
  - The same review for every later service (domain registrar, mail
    service, Stripe, logging service).

**Ranking and reputation** (added 2026-12-19; to plan in its own
session, questions only so far)
- **Few reviews:** a plain average puts one 5-star review above forty
  4.8s. The usual fix is a weighted average that pulls towards the
  site's mean until there are enough reviews (a "Bayesian average").
  Also: how new artists with no reviews get seen at all, and whether
  "most recent" stays an option next to "best rated".
- **What counts:** stars only, or also completed orders, answer time,
  how full the shop is. Works vs artists: a work has few reviews, so
  perhaps it borrows from its artist's.
- **Hidden reviews:** reviews are hidden from the public for the
  review window unless both sides wrote ("Windows" in `reviews.ex`);
  the ranking must use only what is public, or it leaks them.
- **Answer time:** from the conversation events (time from a buyer's
  message to the artist's next reply). Which messages count (only the
  first of a run? nights?), and over what period (last 90 days?).
  Shown roughly ("usually answers within a day").
- **Last seen:** a `last_seen_at` on the user, updated at most every
  few minutes (not on every request). Shown roughly ("active this
  week"); a privacy question for the policy.
- **Buyers' stars:** buyer reviews aren't public today. Decide who
  sees them (only artists the buyer orders from or writes to?), and
  what a vendor sees for a buyer with no reviews yet.
- **Gaming:** self-dealing (S-18) is fixed in the same group, since
  stars decide the ranking.

**Likely reworks**
- **#46 The onboarding rework** (its own planned session, probably with
  mockups). Today: a three-step profile form
  (`vendor_live/profile/form.ex`: Shop Info → Bio & Images → Payment);
  step 1 creates the artist row (`onboarding_step`), only the last
  Save sets `onboarding_complete`. To think about:
  - whether the steps are the right ones, in the right order, and what
    Back / Next and the menu do mid-way (both lead to `/vendor`);
  - right after step 1 a vendor can already add works and collections
    (`/vendor/products/new`, `/vendor/collections/new`): fine, or wait
    until the profile is complete?
  - whether `bio` and `medium` should stay nullable (every page copes
    with a missing `medium` through `CustomComponents.mediums/1`, but a
    new page could forget);
  - **the admin can't save an unfinished profile:**
    `Artist.admin_changeset/2` is built on `activation_changeset/2`,
    which requires a bio (75+ characters) and mediums, so for a
    profile saved only up to step 1 the admin can change nothing, not
    even the status. ("Mark removed" in the admin list still works.)
    Likely fix: the admin changeset uses step-1 checks while
    `onboarding_complete` is false, and "a public profile is complete"
    moves into `Artists.activate_artist/1` (today it only checks for a
    photo). That would also stop a vendor who finished step 2 from
    going public before step 3;
  - tests that walk through the whole flow, including stopping and
    coming back.
- **#23 Featured works on the artist page.** Today the Works tab shows
  the 4 newest available works as a stand-in, and the home page's
  artist cards use the first of them as the banner (both through
  `Products.list_newest_artist_products/2`). Suggested shape: an
  optional `featured_position` (1–4) on products, a "Feature on my
  page" switch in the vendor's list, and the newest works filling the
  places not chosen.
- **Form recovery after a dropped connection** (Wi-Fi blink, phone
  asleep, every deploy, Fly's auto-stop). The page starts over from
  `mount`; LiveView puts typed text back only for a form that (1) has
  a `phx-change` handler, (2) has an `id`, and (3) keeps its state in
  its own fields. To do:
  - stars in the buyer and vendor review forms (`ReviewLive.OfBuyerStep`,
    `OfVendorStep`): the rating is in `@stars`, outside the form. Fix
    as in `OfProductsStep`: a hidden `<input name="stars">`, read in
    `form_changed`;
  - the pick-up form (`ConversationLive.Show`, `submit_schedule`): no
    `phx-change`;
  - the new-collection modal (`VendorLive.ProductForm`,
    `save_new_collection`): no `phx-change`, no `id`; the modal also
    closes on reconnect;
  - photos can't be recovered (browsers don't refill a file field):
    at least a plain message on the product form;
  - then all other forms (about 30; search for `<form` and `<.form`).
  Test by hand: type into a form, restart `mix phx.server`, see what
  comes back.
- **Logging in from the artist page doesn't come back to it.** "Log in
  to message" on the Contact and Commissions tabs goes to
  `/users/log-in`, and afterwards the visitor lands on the usual page.
  `:user_return_to` (`UserAuth`) is only stored when a logged-out
  visitor is bounced from a page that needs log-in. Fix: pass the
  artist page along (a `return_to` the log-in page stores in the
  session, checked to be a path on this site). Same for "Create an
  account".
- **#26 New artist fields:** a motto (one short line under the name,
  separate from the temporary `announcement`); a returns policy (the
  artist's own text, at the end of the Shop tab); studio visits
  (whether and how: by appointment, open-studio days; a "Studio"
  section on the Contact tab, e.g. "Fernwood, Victoria. Studio visits
  by appointment — ask in a message").
- **#33 Photos that are too large** (over ~52 MP are refused; the
  browser now shrinks most photos before upload, but not HEIC outside
  Safari, nor some PNG/TIFF/AVIF). Ideas: a short plain-words guide
  next to the message, per device (iPhone: share by Mail and pick
  "Large", or set the camera back to 24/12 MP; Samsung: leave 50/200
  MP mode; Mac: Preview → Tools → Adjust Size; Windows: Photos →
  Resize); a "Photo tips" page (also lighting, backgrounds, cropping);
  a link to a trustworthy tool that shrinks photos without uploading
  them. Once a year, check what new phones save and whether the
  limits (25 MB, 52 MP) still cover them; raising 52 MP costs memory
  (a 48 MP photo peaked at ~460 MB), so measure first with
  `Release.time_photos/1`.
- **#32 Rotating photos:** uploads are turned upright from the photo's
  own orientation note (EXIF), but a photo *taken* sideways looks
  sideways on the phone too. A "rotate left / right" button next to
  each photo, re-making the sizes from the private `source.webp`.

### Before public launch

- **#9 User anonymization ("forget me")**, for privacy requests
  (PIPEDA, Quebec's Law 25): anonymize rather than hard-delete, so
  orders, reviews and reports stay intact for the other person. Her
  preference: forget as little as the law allows. Likely one
  `Accounts.forget_user/1`. Points to settle (her reading first):
  - **Links survive:** everything points to the user by id, so keeping
    the `users` row keeps every link.
  - **The username** is `null: false` and unique: replace it with one
    made from the id (`former_member_1234`), or show "a former member"
    for a `:removed` user. Pages read it from the user's row.
  - **Copies on orders:** each order stores `artist_name`; forgetting a
    vendor should blank it on their orders too.
  - **What the person wrote** (messages, reviews, report texts): the
    other person in a conversation has a stake in it, and artist
    reviews are public. From keeping the text under "a former member"
    to removing it.
  - **A vendor's profile:** name, bio and photos are personal data
    too; probably `soft_delete_artist/1` plus deleting the photo files
    (and the works' photos?).
  - **The law:** PIPEDA allows keeping what is still needed for a
    legitimate purpose (e.g. records of sales); Law 25 adds stronger
    rights to removal. Which fields are needed for what, for how long.
  - Also depends on the per-foreign-key decisions in Phase 7 of
    `docs/plans/2026-09-17-entity-removal-consistency.md`. A true hard
    delete of users stays for testing (or accounts with no history).
- **A work should always have a category** (decided 2026-10-23). The
  product form requires one, but `products.category_id` is nullable,
  and hard-deleting a category empties it on that category's works
  (`AdminCategories.hard_delete_category/1` only refuses when the
  category has *available* works). Plan: a catch-all category (e.g. "A
  class of its own") that such works move into, then make
  `category_id` required in the database. Until then
  `Products.shown_collections/2` skips works without a category, and
  the all-works page (`filter_products/1`), `list_similar_works/2` and
  `shown_collections/2` handle "no category": revisit them afterwards.
- **#42 Photo files no row points to.** Rare cases still leave files
  behind: the server stops between the commit and the file delete,
  storage is unreachable then (logged as "Deleting photo files ...
  failed/crashed"), the server stops while a new photo is written, or
  a future delete path forgets `Images.delete_files/1`. A scheduled job
  would list the image folders in storage, compare them with
  `product_images` and `artist_images`, and delete the rest: only
  folders older than a day, logging what it deletes, "report only"
  mode first. Cost of waiting: storage space, and an orphaned photo's
  address keeps working.
- **#31 "New works" on the home page** shows the 8 newest works
  (`Products.list_newest_works/1`), so one artist adding a batch fills
  most of it. Better: a curated choice (like #30) or the best-reviewed
  works. A stopgap if needed sooner: at most 2 works per artist.

### Later

- **Billing commissions through the site.** Only works that are for
  sale (`Products.for_sale?/1`) can go in an order. A commission (the
  artist describes the work and sets a price) isn't a listed work, so
  it needs its own way into an order, e.g. a "commission" item the
  vendor creates in the conversation, and a button that opens the
  conversation with the artist.
- **#25 Following artists:** a button to opt in, and a clear way for
  vendors to send updates to their followers.
- **#7a Smart search** (discussed 2026-11-17): search works by meaning,
  with text and image embeddings, maybe a chat helper on top.
  Embeddings from a hosted service (an API call per save and per
  search), not a model on our small server. Vectors in Postgres with
  pgvector: Fly's own `flyio/postgres-flex` image doesn't include it
  (checked 2026-11-17); Fly Managed Postgres and Neon do. A job queue
  (Oban) for computing embeddings after a save, retries, and
  re-embedding after a model change. The private `source.webp` of
  every photo stays, so image embeddings can be computed later. Search
  text goes in the privacy policy.
- **#29 "You may also like"** shows the 4 newest works by other artists
  in the same category (`Products.list_similar_works/2`); a better
  measure later means changing that one function.
- **#22 A phone app:** an installable web app, LiveView Native, or a
  separate app; to decide.
- **#34 Photo processing at scale.** Each machine processes at most 2
  photos at once (`Images.Limiter`, set in `config.exs`); a photo
  waits up to 30 s, then gets "The site is busy". Big HEIC/AVIF/PNG/TIFF
  may use only one of the two slots. Fine for the test rounds and the
  first months. Later: more memory or machines and the right number of
  slots; a job queue (Oban) so photos are processed after the page has
  moved on and survive restarts; a progress line per photo.
- **Clustering before a second Fly Machine.** PubSub (live messages,
  order updates, the unread dot) only reaches pages on the same
  Machine. `DNSCluster` is in `application.ex`, and
  `rel/env.sh.eex` names each Machine and sets `DNS_CLUSTER_QUERY`.
  When adding a second Machine, check that they really connect and
  share the same Erlang cookie.
- **A PubSub pass, so open pages don't go stale.** A stale page can no
  longer cause a wrong write (the contexts check the row as it is
  now), but it can *show* old things until a reload: a vendor's
  dashboard after an admin changed a work, the admin lists after a
  change in another tab, public pages after a work is withdrawn. Only
  conversations and orders broadcast today. One design pass: which
  changes reach which open pages, which topics, and the cost (every
  broadcast reloads every subscribed page). Includes: no broadcast
  when a message is deleted, so the other person sees "Message
  deleted" only after a reload.
- **Archived conversations: three gaps**, unreachable until an admin
  can archive a conversation; fix them together with the
  `/admin/conversations` page:
  - `find_or_create_conversation/2` can find an `:archived` row, so a
    buyer who clicks "message artist" again gets a page that 404s.
    Needs a decision: revive the old thread, or start a new one?
  - `create_message_event/4` doesn't check the conversation's status,
    so someone with the thread open when it's archived can keep
    posting until they reload.
  - `get_or_create_system_conversation/1` isn't scoped by status, and
    the unique index allows one system conversation per user whatever
    its status: once it's archived, system messages go into it and
    nobody sees them.
- **Product `status_changed_at`:** Artist, Category and Review have
  it, Product doesn't ("when was this work archived?"). A migration
  plus `maybe_set_status_changed_at/1` in `Product.status_changeset/2`.
- **The flag-cleanup race:** `HardDelete` locks the entity's row, but
  `Flag` has no foreign key for that lock to block, so a report made
  between the clean-up and the delete can outlive its subject.
- **Foreign-key cascades:** only Artist has real cascades; Product's
  dependents (`product_reviews`, ...) aren't cascaded yet.
- **ILIKE wildcards** aren't escaped in `with_search_term/2` and its
  siblings (low severity).
- **The test audit (#19)**, alongside the other work: walk through each
  area's tests as it's worked on. Also decide whether to add a small
  browser test suite (Playwright, e.g. `phoenix_test_playwright`) for
  what only a real browser exercises: our JavaScript and flows across
  several pages. It slows every test run and needs Node + a browser.
