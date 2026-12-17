# The old order of work (2026-09-25 to 2026-12-17), archived

Moved here word for word from `NOTES.md` on 2026-12-17, when the new
"Order of work" (three test rounds) replaced it. Kept because:

- it records how the finished steps were done and why (design system,
  the Fly deploy, image storage, the security audit);
- steps 4–7 near the end still hold the details of open items that
  the new order of work points to: admin tools (step 4), logging,
  warnings, the health check, keeping libvips up to date (step 5),
  the dev leftovers in the image (step 6), the dev-only conversation
  delete (step 7).

When an older bullet in `NOTES.md` or a plan doc says "step 2c" or
"step 5" of the order of work, it means this file.

### Re-planning for the first test round (started 2026-12-09, in progress)

The developer felt "permanently 4–5 months away" from a production-ready
site. Agreed: make **a first test round with friends its own milestone,
with a much smaller bar than public launch**, and re-sort the whole of
NOTES around it. Their feedback is expected to change the picture.

**The first round (her answers, 2026-12-09):**
- About **10 people**, all in **Victoria**. A larger round of more
  distant testers comes second.
- Delivery not tested; pickup probably not either (maybe once, between
  her and her sister or a friend or two).
- What she wants to learn:
  1. Overall, would a typical artist in this town like the site? Is it
     easy to use? Is it attractive? Anything annoying or obviously ugly?
  2. How they find **onboarding**.
  3. How they find **their shop**: adding and deleting works.
  4. How intuitive the **messages flow** is (the order's conversation
     thread). It's a bit unusual; she doesn't know of an online market
     that works quite like this.
  5. **Is something missing, or not wanted?** Do artists really want to
     offer commissions? To tell visitors about their other events or
     projects? Will they insist on something we don't have (videos,
     ...)?

**Agreed steps:**
1. Claude sorts every open item in this file into three groups:
   **before the first round / before public launch / later**, with a
   one-line reason each; she corrects the sorting. (Fresh session after
   `/clear`.) Things that only matter for strangers or for many users
   (payments, most admin tools, logging and alerts, most remaining audit
   findings) are expected to move after the first round; the five
   questions above decide what stays.
2. She walks through the site as a tester would (artist side and buyer
   side) and notes every UI problem and moment of friction; Claude can
   drive the preview with the browser tool while she watches. Her own UI
   problems not yet in NOTES go in here.
3. Pick a target date and cut the list to fit it, rather than
   estimating the list and accepting the date.
4. The result replaces "Order of work" below.

**Progress:** step 1 drafted 2026-12-09 in
`docs/plans/2026-12-09-first-test-round-triage.md`. Decided 2026-12-10:
**three rounds** (~10 friends and family → 20–30 artists she doesn't
know → public launch, feedback worked in between); real mail from
`localpalette.ca` before the first round; ~10 sample profiles clearly
marked as not real, plus her own and probably her daughter's real
profiles; testers' data wiped by default but saved first as
"tester seeds", so a tester who asks gets their profile back as
inactive; admin tools after the first round (tentative), definitely
before the second. Next: her walk-through (step 2); its findings go
into the triage doc's "UI gaps" section.
*2026-12-17:* walk-through done and sorted into the triage doc
(changes: basic logging and minimal admin pages move before the first
round). **Target dates:** first round early–mid March 2027, second
round late April–early May, launch June. The first round's list isn't
cut: unpaid testers should see something fairly ready. Checkpoint end
of January. Order for the first round agreed (mail + domain → bugs →
header and phone layout → page by page → logging + minimal admin →
sample profiles and database start-over), with long-lead work in
parallel (accountant, payments in test mode, security reviewer); see
the triage doc. Next: step 4, the triage becomes the new "Order of
work" here, and the stale bullets go.

**Known blocker to check first:** registration sends a confirmation
email (`UserLive.Registration`), and on Fly sending always fails (no
real mail yet). Check whether a new tester can get in at all; if not,
either a basic real mailer or accounts made for them by hand.

Note: the guiding goal below (testers "look carefully once", so admin
tools first) was written for testers in general. For ~10 friends who
can simply be asked again, it may not hold; to reconsider in step 1.

### Order of work (agreed 2026-09-25)

Guiding goal: put a version in front of a few invited testers (friends,
family, local artists who may become real users). Their goodwill is
limited — they'll likely look carefully once — so what they see should be
close to the real thing, and admin support tools must exist so their
mistakes can be cleaned up quickly. Debt is paid as we go (clean up the
area being worked on), not in big dedicated passes — except formatting,
which is mechanical and done once, up front.

0. **Housekeeping** — done 2026-09-25 (`mix format` sweep, docstring
   trim, compose-box bug).
1. **Design system + branding** — mockups → pick a direction → DaisyUI
   theme, layout/nav (incl. the small-screen nav issue), shared
   components, LocalPalette name (#14), a favicon (*2026-12-03:* the
   link pointed at a missing `/images/favicon.ico`; it now uses
   Phoenix's default `/favicon.ico`, still to be replaced); restyle only the key public pages
   (home, artist page, store). Later pages get the new look as they are
   built or reworked. Consider a throwaway branch for trying directions.
   Agreed approach (2026-09-25):
   - Developer collects reference screenshots, with a line on what she
     likes about each (colours, fonts, artwork layout, spaciousness).
   - Claude builds 2–3 static mockups of one key page in different
     directions; the developer picks one.
   - The chosen direction becomes a DaisyUI theme plus shared
     components in `core_components.ex`.
   - Then restyle page by page, with Playwright screenshots of each
     result for review.
   - Minimal JS; DaisyUI + Tailwind only — keep the site lightweight.
   - Logo: the developer's daughter is designing it; the favicon comes
     from it.
   - Plan doc / design brief: `docs/plans/2026-09-28-design-system.md`.
   - **Audience (guiding principle):** launch city is Victoria, BC, with
     an older population. Many artists will be over 60, a good share
     over 50, likely most over 40. Design for intuitive and easy over
     flashy: comfortable text size and contrast, large click targets,
     buttons labelled with words (not icon-only), nothing that only
     works on hover, familiar patterns, few steps, clear confirmations.
2. **Private deployment (just the developer)** — Fly.io, Tigris for image
   storage (#17, #18), basic-auth password on the whole site. Done step
   by step with a written runbook in `docs/deploy.md`; finish by tearing
   the app down and rebuilding it from the runbook. Add a GitHub Actions
   workflow running `mix precommit` around this time. No continuous
   deployment — `fly deploy` stays manual.
   *Changed 2026-10-29:* a plain Fly deploy now comes before image
   steps b and c (uploads on the deployed site are lost on each deploy
   until c is done; fine while only the developer uses it). Done so far:
   release files (`mix phx.gen.release --docker`), the site-wide
   password (`ArtsyNeighborWeb.Plugs.SitePassword`, required in prod by
   `runtime.exs`), and patch updates of Phoenix, LiveView, Bandit and
   Plug. Then the full update, also 2026-10-29: all libraries at their
   latest, LiveView 1.2, Elixir 1.20.4 and Erlang 29.1.2 (Homebrew on
   the Mac; the same versions in the Dockerfile). Deployed 2026-11-02
   with an unmanaged Fly Postgres 17 (chosen 2026-10-28 for cost);
   runbook written 2026-11-03; first `pg_dump` backup taken and
   restored 2026-11-03.
   Region: San Jose (`sjc`), chosen 2026-10-30. Fly no longer offers
   Seattle; Toronto (`yyz`) would keep data in Canada but is about
   twice as far (~60–80 ms per round trip vs ~25–40), and payments will
   go through the US anyway. The database must be in the same region
   as the app.
   **Done 2026-11-04:** a practice teardown + rebuild from the runbook,
   still on Postgres 17 (new app `an-preview-g3ukxp`, the old
   `an-preview-wm0upn` destroyed). Also the Mac backup: no second
   drive; the 2 TB Kingston drive reformatted as APFS with a `Backup`
   volume (Carbon Copy Cloner, home folder) and a `TimeMachine`
   volume, plus a checked `pg_dump` of the dev database.
   **Next, in this order (agreed 2026-11-03, updated 2026-11-04)**, one
   change at a time so a problem is easy to trace back:
   1. ~~Update `ecto` and `phoenix_html` for the two security
      advisories, `mix precommit`, deploy.~~ **Done 2026-11-04**
      (`52f8ce1`: `ecto` 3.14.3, `phoenix_html` 4.4.0; deployed to the
      preview, the first "deploying a change" run, all good).
   2. ~~macOS upgrade from Sonoma 14.7.7, after a fresh CCC copy that
      has been spot-checked.~~ **Done 2026-11-05** (to macOS 27.2,
      ahead of image storage after all — developer's choice).
   3. Check the dev setup still works (Homebrew/Xcode command-line
      tools, `mix phx.server`, `mix test`, Postgres.app).
      **2026-11-06:** `mix test` (781 pass), `mix phx.server`,
      Postgres.app 17 and the dev data all fine. One breakage, fixed:
      the downloaded Tailwind binary has an invalid code signature,
      which macOS 27 refuses (killed on start, exit 137; see Known
      limitations). Also done the same day: Xcode command-line tools
      updated (clang 21), `pkgconf` reinstalled, `node` 24.5 → 26.13,
      old `icu4c@77` removed, and the two compromised root
      certificates removed from `/etc/ssl/cert.pem` with Homebrew's
      script (tested first: GitHub, Fly and Hex still connect).
      `brew doctor` is clean. Homebrew installs ready-made packages
      again: `brew install vips` (8.18.7, with libheif 1.23.7 +
      libde265) worked in minutes, and it reads HEIC (tested with a
      file made by `sips`). So the Mac can use system libvips with
      HEIC like the server — the image plan's "Mac (dev): no HEIC"
      section needs updating at the start of step b.
   4. Postgres.app 17 → 18 on the Mac (see Tech debt), restoring the
      dev data.
   5. Tear down the Fly preview again and rebuild it, this time with
      the new database created directly on Postgres 18.
   **Changed 2026-11-04 (developer's choice):** before items 2–5, do
   (i) image storage b–c below (plan:
   `docs/plans/2026-10-28-image-storage-and-resizing.md`; Tigris is
   c), then (ii) a script that fills the Fly preview database with the
   seed data. Points to settle for (ii): `seeds.exs` starts with
   `Repo.delete_all(...)` on every table, so it would also wipe the
   preview's admin account; a release has no `mix`, so it has to run
   another way (e.g. `bin/artsy_neighbor eval` or a function in
   `ArtsyNeighbor.Release`); and the seed images must go into Tigris,
   which is why (i) comes first.
   Until step 5, the Fly database stays on Postgres 17. Meanwhile, work
   that doesn't touch the Mac's setup (e.g. planning image storage b–c,
   the Neon question).
   Image storage was planned to come first (agreed 2026-10-28, see #17),
   in three commits:
   - **a. Cleanup** — done 2026-10-28: all of `uploads/` gitignored and
     untracked (files kept on disk); the placeholder images and
     `logo.svg` moved into `images/site/`; unused drafts moved out of
     the repo to `~/Code/artsy-neighbor-design/`.
   - **b. `Storage` module + automatic resizing (#24)** — **done
     2026-11-09** (commits `b565be3`, `a935172`, `60a59b7`, `973fa3d`
     and the display-sites commit), dev still on local disk. The
     database's `path` column holds either an old-style web path
     starting with `/` (shown as-is, so no data conversion was needed)
     or a key (`products/<product id>/<random id>`, a folder holding
     `source.webp` + `large`/`medium`/`thumb.webp`); pages always show
     photos through `Images.url(path, size)`. A large private copy
     (`source.webp`, ≤4096px) is kept so sizes can be regenerated
     later (and image embeddings recomputed) — with all metadata
     stripped, never the raw upload, since phone photos carry GPS
     location. Also came with it: product `:draft` status, "needs a
     photo" rules, background photo processing with a limit of N at a
     time. Details and decisions: the plan doc. Left over: the missing
     `wall_art.jpg` in dev data (fix by hand; the sample data now gives
     "Other Art" no picture, so the placeholder shows).
   - **c. Tigris** (created from Fly with `fly storage create`, no
     separate account) as the first part of the deploy, plus backups:
     a scheduled copy of the bucket to a second place, and database
     backups, both in the runbook. Before signing up for Fly: decide
     whether to use a project email address rather than a personal one
     for service accounts (Fly, domain, later Stripe).
     - **libvips on the server** (added 2026-11-09). The `image`
       library needs libvips with HEIC support (libheif + an HEVC
       decoder). On the Mac it is Homebrew's (`brew install vips` plus
       `VIX_COMPILATION_MODE=PLATFORM_PROVIDED_LIBVIPS`, see README).
       The `Dockerfile` doesn't install it yet: the build stage needs
       libvips' development package and the same setting before `vix`
       compiles, the runtime stage the libvips library. Check that
       `test/artsy_neighbor/image_setup_test.exs` (decodes a HEIC)
       passes in that image, or iPhone photos get the "can't read
       HEIC" message on the real site.
     - **Storage.S3** (Tigris): two buckets, public for the display
       sizes and private for `source.webp` (see the plan's "Public vs
       private storage").
     - **Reconsider image-processing memory before inviting testers**
       (added 2026-11-09). Processing a photo needs a lot of memory
       (measured on the Mac 2026-11-09: ~370 MB peak for a 12 MP photo,
       ~520 MB for the worst case still allowed, a 52 MP 16-bit TIFF),
       and the Fly machine has 512 MB. Step b adds an adjustable limit
       of N photos processed at a time per machine (config, starting at
       N = 2). Measure on the real server, then decide together: the
       machine's memory (1 GB is ~$3/month more than 512 MB) and N.
       One-at-a-time was rejected: it becomes a hidden queue when many
       artists upload at once.
       **2026-11-15, first real test:** uploading two iPhone photos at
       once from the phone got the app killed for lack of memory on the
       512 MB machine ("Out of memory: Killed process ... beam.smp"; the
       phone showed "no internet connection"). One photo worked.
       Developer's choice: 1 GB machine (`fly.toml`), N stays 2, no swap,
       so that running out of memory stays visible in the logs rather
       than turning into slowness. On 1 GB two photos worked. Fly's
       memory graph is too coarse to show the processing peak (no bump
       during the save; ~383 MB "used" at rest; details in
       `docs/tigris.md` §3.5). Saving also felt slow (a few seconds).
       **2026-11-16, measured with the timing log lines** (table in
       `docs/tigris.md` §3.5 check 7): a 12 MP phone photo takes ~5 s
       to process on Fly and <1 s to store; a 9 MP painting 4.6 s, so
       the time barely depends on the photo's size (making the three
       display sizes costs about the same for any big photo, and both
       fit under 4096px, so `source.webp` is encoded at full size, q95).
       Photos of one save go one after another: 2 photos ~11 s, 5 ~30 s.
       Memory: ~470 MB peak for one photo, ~310 MB at rest, so 1 GB is
       enough for N = 2. The iPhone sent JPEG, not HEIC. To try with
       step 3 (browser shrinking), measuring each on the Mac first:
       the WebP encoder's `effort` setting (lower = faster, slightly
       bigger files), and making the three display sizes in one pass
       instead of re-reading `source.webp` three times. A more
       fundamental fix is still needed before testers (#34).
     - **Next, in this order (agreed 2026-11-16):**
       1. ~~Photo timing logs and #39 (deleting a photo deletes its
          files)~~ — **done 2026-11-16** (`d00cb11`), deployed; check 6
          passed and timings measured on Fly (above).
       2. The script that fills the preview database (item (ii)
          above), so the developer's daughter (illustrator, helping
          with looks and logo) can see the site with content.
          **Done: run on Fly 2026-11-17** (`fcb57c7`, plus `db38e13`:
          a hand-made "Paintings" with another slug clashed on the
          unique name, so categories are now skipped by slug or name).
          All 13 artists, 81 works and 105 photos in about 10 minutes;
          the studio got its own login (`anna.demo@example.com`, the
          admin already has an artist profile). Written 2026-11-16
          (after a code
          review: goes in through the site's own activate/publish
          rules, one failing artist is removed again and doesn't stop
          the rest; plus `Release.remove_sample_data/0` and
          `Release.check_before_launch/0`):
          `ArtsyNeighbor.SampleData` + data files in
          `priv/repo/sample_data/`; on Fly
          `Release.add_sample_data/0` via `rpc` (`docs/deploy.md`
          §5.1). Add-only; all 13 artists (the six original seed
          artists got generated initials avatars: their old photos
          were dev-only and too small),
          photos through `Images.process_upload/3` into Tigris, the
          developer's studio linked to the admin account. `seeds.exs`
          and `demo_data.exs` now use the same module, so on the Mac
          their photos go into storage too. Password `DevPassword1!`
          kept (developer's choice 2026-11-16: private repo + site
          password; audit item "Seed accounts have a published
          password"), so the sample accounts must go before testers
          (`docs/deploy.md` §10: `remove_sample_data`, then
          `check_before_launch`). The developer plans to start the
          preview's database over before testers anyway.
       3. **Photo speed** (#34; order agreed 2026-11-16 after measuring
          on the Mac where the time goes: for a 12 MP photo, decoding
          47 ms, shrinking to the three sizes 23 ms, encoding
          `source.webp` at full size q95 988 ms, encoding the three
          display sizes 490 ms, i.e. ~95% is WebP encoding; Fly is ~3×
          slower). **Seen on Fly 2026-11-17 (the sample-data run, 105
          photos of 1–2.5 MP in a row):** for the first ~80 s each photo
          took ~1 s to process, then 5–17 s for the rest of the 10
          minutes, with no wait in the limiter and memory under 420 MB.
          Very likely Fly's shared-CPU limit: a shared CPU may run at
          full speed in bursts, and is slowed down to a small share of
          a core once the burst allowance is used up (to check: the
          app's CPU panels in the Fly dashboard Metrics around 19:10
          UTC). So measure a *series* of photos, not one (a vendor
          adding 20 at once), and see whether 3a's savings keep a
          series within the burst; otherwise a bigger CPU (cost) or
          a queue that spreads the work out.
          *Found 2026-11-17:* the sample photos are small (almost all
          0.6–1.4 MP, 1200 px wide), so that run measured about a
          twelfth of a phone photo's pixels. Fly's numbers (docs.fly.io
          "CPU performance"): a shared CPU is guaranteed 6.25% of a core
          (5 ms in every 80 ms); unused time builds up a burst balance
          of at most 500 s at full speed, and a new or restarted
          Machine starts with only 5 s, which fits the slowdown right
          after a deploy. The preview's `fly.toml` stops the Machine
          when idle (`auto_stop_machines = 'stop'`,
          `min_machines_running = 0`), so it probably starts each visit
          with that 5 s too; the real site should keep one Machine
          running so the balance can build up (an idle Machine earns
          it back in about 2 hours). Prices (US, per month, billed per second):
          shared-cpu-1x 1 GB $6.70 (now), shared-cpu-2x 2 GB $13.39,
          performance-1x 2 GB $33 (a full core, never slowed down),
          performance-2x 4 GB $66.
          **Measuring:** `Release.time_photos/1`
          (`ArtsyNeighbor.Images.Timing`) processes 20 sample photos
          enlarged to phone size (4032 px) in a row, like real uploads,
          prints wall time and CPU time per photo, and deletes them
          again. CPU time doesn't depend on Fly slowing the CPU, so it's
          the number to compare before/after and to plan capacity
          with. **Before 3a, on the Mac: 1.48 s CPU per photo** (about
          2,400 photos an hour per full core). **Fly before 3a
          (2026-11-17, 17:12 Vancouver time):** 8 photos at full speed, ~3.9 s
          CPU each (2.6× the Mac; wall = CPU + 0.2–0.8 s storing),
          then the burst ran out (after ~45 s of CPU, 13 s of it the
          run's preparation) and photos 9–20 took 45–110 s each, about
          7% of a core. 16.5 minutes for 20 photos, peak memory 464 MB.
          Correction: the slowed-down photos showed ~6.5 s CPU, not
          3.9, so CPU time is only fair for full-speed photos; the tool
          now reports those separately. At 3.9 s: our shared CPU
          sustains ~60 photos an hour, a full burst ~130 photos, one
          performance core ~900; Victoria's 20 artists × 20 photos in
          an hour needs ~400. While slowed down, a photo takes over a
          minute. One artist's photos go through the limiter one after
          another (one slot at a time), so they never wait on each
          other; but with 2 slots and a 30 s wait, a *third* artist
          saving photos while two others are being processed would
          get "site is busy".
          **3a written 2026-11-17, review fixes 2026-11-19 (Mac: 1.48 s
          → 0.57 s CPU per photo):**
          effort 0 for `source.webp`, effort 2 for the display sizes
          (libvips' WebP writer called directly: `Image.write/3`'s
          1–10 effort scale can't reach 0), the upload decoded once
          into memory instead of four times, and the four files stored
          at the same time. `source.webp` stays first and in the
          foreground (no background job until Oban, see 7a).
          **Fly after 3a (2026-11-19, 13:14 Vancouver time):** photos
          2–8, the same ones as in the run before, at full speed:
          **~1.5 s CPU each, was ~3.8 s (2.5× less, as on the Mac)**;
          storing 0.1–0.24 s, was 0.26–0.76 s. 20 photos in 5.2
          minutes instead of 16.5; slowed-down photos took 37–53 s
          instead of 45–110; peak memory 453 MB. The first photo is
          slower in every run (3.1 s; 4.6 s before): getting started.
          Lesson: photos 9–14 showed 3.5–4.7 s of CPU *and* the same
          processing time, so mild slowing down raises both together
          and the tool's "full speed" rule (processing < 1.25 × CPU)
          didn't catch it; it only caught heavy slowing down. Fair
          comparisons: the same photos at the start of a run, on a
          Machine that has been idle (or on the Mac, never slowed). So
          the tool's summary now reports photos 2–8 instead, and warns
          if they were clearly slowed down.
          At 1.5 s: one performance core ~2,400 photos an hour; our
          shared CPU ~150 an hour sustained, a full 500 s burst ~330
          photos; Victoria's ~400 in an hour is ~17% of one
          performance core.
          Load to plan for (developer, 2026-11-17): 10–20 artists
          onboarding at the same time in Victoria; for Vancouver
          (bigger, its own instance), several hundred at once.
          Measure on Fly with the timing logs after each:
          a. Server tuning, no JavaScript: a lower WebP `effort` (on
             the Mac, 2500px: effort 4 = 335 ms / 1113 KB, effort 2 =
             171 ms / 1119 KB, effort 0 = 99 ms / 1143 KB), and make
             `source.webp` *after* the display sizes, in the
             background, so the artist only waits for the sizes. Also
             consider making the sizes in one pass. Guess: ~5 s → 1–1.5
             s per photo on Fly.
          b. Process each photo as soon as it's picked, in the
             background, so most of the work is done before Save.
             *DONE 2026-11-20:* each photo is checked as soon as it has
             uploaded ("Checking the photo…" → "Ready ✓" or the problem,
             with Try again for problems on our side); Save only stores
             (~0.1 s) and waits by itself for photos still being
             checked. Temporary files per page in
             `Images.PreparedFolders`. Checked in Chromium on the dev
             site. Details in the plan doc, "3b".
          c. Shrink photos in the browser before upload (smaller
             uploads on slow connections, less server work): quick
             trial on an iPhone and the Mac, then the hook. The trial
             page (`priv/static/trials/`, plus `trials` in
             `ArtsyNeighborWeb.static_paths/0`) is temporary: remove
             both when 3c is done. `Release.check_before_launch/0`
             refuses while it's still served.
             *DONE 2026-11-20:* the hook `assets/js/photo_shrink.js`,
             checked in Chromium, Firefox and WebKit and on the
             developer's iPhone on the preview (details and what was
             added beyond the plan in the plan doc, "What was built");
             trial page and its `trials` entry removed.
          Very large photos: #43, measured, decided and *DONE
          2026-11-21* (big photos use only one of the two limiter
          slots; a message on the photo's row instead of a question),
          together with #44 (moving images).
          **Plan for c then b (2026-11-19, order: 3c, 3b, then the
          audit):** `docs/plans/2026-11-19-browser-shrinking-and-early-processing.md`.
          Decided: the browser only shrinks; it never makes the
          display sizes. The server must encode every file it serves
          itself: a crafted image can attack visitors' browsers (e.g.
          the 2023 WebP flaw CVE-2023-4863, used in real attacks), and
          encoding is the expensive part anyway, so making the sizes in
          the browser would save only the cheap shrinking.
       The audit of 2026-11-15
       (kept locally in `docs/private/`, which git ignores)
       is to be addressed after these. *Started 2026-11-21*, in the
       audit's suggested order (S-1, S-2, S-3+S-4, then the crashes
       C-1 to C-3, before anyone else uses the preview):
          S-1 (order buttons acted on any order): *DONE*, in two
          commits. Page fix (2026-11-21, `c933d30`): the conversation
          page looks every order up within its own conversation and
          checks the role for the vendor-only buttons. Then
          (2026-11-23): the `Orders` functions take the `current_scope`
          and check who is acting themselves (Phoenix 1.8's
          convention), so no future page can forget the checks.
          Admins may cancel orders and remove items (recorded as from
          the platform); console recipe in `docs/deploy.md` §6 until
          the admin pages have order tools (step 4). Same commit:
          one-of-a-kind works can no longer reach quantity 2, and the
          unused `amend_order/2` was removed.
          From that commit's code review (fixed in it): admin changes
          now reach both inboxes; only works for sale can go in an
          order (decided: also for the vendor, so a paused artist has
          nothing to add); no empty orders; the complete-purchase page
          re-reads the order before acting; logged-out clicks on the
          product page no longer crash it.
          Left for later, from the same review:
          - With audit C-6 (step 5 above): two changes to one order at
            the same moment can still overwrite each other.
            *DONE* 2026-11-30 with C-6 (below).
          - With audit C-11 (unread badge, ask before changing it):
            buyer and vendor order changes (confirm, cancel, items,
            pick-up) don't move `last_event_at`, so after a reload the
            other side sees no unread dot for them; only the live
            message works. Admin changes do move it
            (`Orders.announce_order_event/1`). Doing the same for buyer
            and vendor would mark the conversation unread for the
            person who made the change too, which is C-11 itself.
          - With audit C-7: the complete-purchase page still *shows*
            the items and total as they were when it opened (the
            buttons now act on the current order). *DONE* 2026-11-30
            with C-6 (below): it can no longer complete at a total
            the buyer hasn't seen.
          - With audit S-15: other public pages' handlers that assume
            a logged-in user (only the product page's two buttons
            were fixed). *DONE* 2026-11-30: the artist page's "Send
            message" too (with the forms below).
          S-2 (an artist profile's owner could be set from the
          browser): *DONE* 2026-11-23. The vendor changesets no longer
          take `user_id`, `onboarding_step` or `onboarding_complete`;
          the server sets them. `Artist.admin_changeset/2` takes an
          owner, used only through `AdminArtists` (admin form,
          fixtures). Creating a profile from a map of params is now
          only `AdminArtists.create_artist/1`; `Artists.create_artist/1`
          takes a changeset, so the name says "admin" wherever an
          owner comes from params. `artists.user_id` is now a unique index, so a second
          profile for one user is a form error, not a site-wide
          lock-out (checked first: no duplicates on dev or the Fly
          preview). The vendor form's unreachable
          `save_artist(socket, :new, …)` was removed.
          If step 1 of a new profile is saved when the user already
          has one (made in another tab meanwhile), the form now opens
          that profile with a message, instead of showing an error on
          a field it doesn't have.
          Noticed meanwhile (not from the audit): a `UserLive.Settings`
          test logs a `FunctionClauseError` on `{:email, ...}` (the
          tests pass). (The unused-default warning for
          `insert_conversation/3` in the inbox page's tests was fixed
          with C-1.)
          S-3 (a vendor could put a work on another artist's page,
          or in another artist's collection): *DONE* 2026-11-23, the
          S-2 way. `Product.changeset/2` no longer takes `artist_id`:
          `Products.create_product/2` takes the owner as its own
          argument (the vendor form passes `current_scope.artist.id`),
          and `update_product/2` can't change it.
          `Product.admin_changeset/2` takes an owner, used only
          through the new `AdminProducts` (the admin product form).
          Every product save (`Products.save_product/1`) refuses a
          collection that isn't the product's own artist's, so the
          admin form can't leave a moved work in the old artist's
          collection either. As a backstop, the collection lists only
          load the artist's own works.
          From the code review (fixed in the same commit): the check
          runs only for a new work or when its collection or owner
          changes; an admin moving a work without choosing a
          collection puts it in the new artist's default one; the
          admin form lists artists of every status, so a work of an
          inactive artist can be edited. Checked first: no work was in
          another artist's collection on dev or the Fly preview.
          `?collection_id=abc` crashing the artist page: fixed in C-5.
          S-4 (a vendor could move a collection to another artist;
          the default collection was known only by its name):
          *DONE* 2026-11-23. A migration adds `is_default` (each
          artist's oldest "Uncategorized"; a new one for any artist
          without; a unique index allows one per artist) and puts
          works with no collection into their artist's default. The
          collection changeset takes only the name:
          `Products.create_collection/2` takes the owner as its own
          argument and works out the position; reordering uses
          `position_changeset/2`. The default collection can be
          renamed but not deleted (`delete_collection/1` refuses it,
          not only the dashboard). With it: the public artist page
          and Shop tab show the default collection when it has works
          for sale, under its own name, last (item 13's old bug had
          turned into its opposite).
          Not done, decided: a dashboard section for works with no
          collection (the audit's suggestion). Since the default
          collection can't be deleted, a work can't lose its
          collection any more; the migration fixed the old ones.
          On dev one work stays without: id 89, "Product 1", which has
          no artist at all (old test data, never shown publicly).
          From the code review (fixed in the same commit): the
          default collection stays last on the dashboard too, with no
          arrows (and nothing moves below it); two collections made at
          the same moment no longer get the same position (the
          artist's row is locked); deleting a collection of an artist
          somehow without a default makes one first; the dashboard's
          delete and the collection form's edit page no longer crash
          on a forged or deleted id (`parse_id/1` moved to the shared
          `ArtsyNeighborWeb.Params`).
          `Products` checks the `current_scope` itself, like
          `Orders`: *DONE* (2026-11-23). Every change to a work, its
          photos or a collection takes the scope and allows the
          owner or an admin (hard delete: admins only).
          Decided with it (2026-11-23):
          - an artist whose profile is `:removed` can still see their
            works but not change them (`{:error, :artist_removed}`,
            with a message on the page);
          - `AdminProducts` refuses non-admins too, as a second guard
            behind the router;
          - admins may also change collections, so there's one rule.
          Same commit: the dashboard's move and archive buttons and
          the product form's photo buttons no longer crash on a
          forged id; the vendor pages look works and collections up
          with `get_own_product/2` / `get_own_collection/2`; positions
          and a photo's work can no longer be set from the params;
          sample data publishes works as the artist.
          From that change's code review (fixed in the same commit):
          the checks use the row as it is now, locked, in the same
          transaction as the change (not the page's possibly stale
          copy); moving works on the dashboard now works for new
          works (they had no position, so the swap did nothing); a
          work or collection deleted meanwhile gives a message, not a
          crash, on the vendor and admin pages; the vendor profile
          form's photo buttons use `parse_id/1`.
          Left for later, same review: other pages still parse ids
          from the browser with `String.to_integer` and crash on a
          forged one: the review steps (`review_live/of_products_step.ex`,
          `of_buyer_step.ex`, `of_vendor_step.ex`), the buyer's order
          page (`order_live/detail.ex`), and the admin artist form and
          product page (`admin_artist_live/form.ex`,
          `admin_product_live/show.ex`). Check them with C-1 to C-3.
          (*Done* 2026-11-27, after C-3; see below.)
          C-1 (the inbox crashed on the deployed site for any vendor
          with a customer conversation): *DONE* 2026-11-27. The
          template asked `Mix.env()` while drawing the page, and a
          release has no Mix. The page now reads it once while
          compiling (`@dev_tools`) and passes it to the template as an
          assign; the dev-only delete button stays (handy for clearing
          test conversations). A new test
          (`test/artsy_neighbor/no_mix_at_run_time_test.exs`) reads
          the code's structure and fails on any use of Mix inside a
          `def`/`defp` or template under `lib/`, on `alias`/`import`/
          `require Mix`, and on any Mix in `config/runtime.exs`.
          Checked with a `MIX_ENV=prod` compile: no warnings.
          From that change's code review (fixed in the same commit):
          the guard test, first written line by line, missed one-line
          functions and `Mix.Project`, hence the rebuild. The dev
          delete now takes the scope and deletes only the vendor's own
          conversation, works on the row as it is now (locked, in one
          transaction with its messages), doesn't crash on a missing or
          forged id, and clears the unread dot and header badge. The
          inbox has a catch-all `handle_event`, so an unknown event
          (on the deployed site, any event) no longer crashes it.
          Found meanwhile: deleting a conversation that has an order
          used to delete its messages and then crash
          (`orders.conversation_id` has no cascade); now it's refused
          with a message.
          Agreed order for the rest (2026-11-27): C-2 only the crash
          fix (a missing `medium` list counts as empty); reworking the
          onboarding flow is its own later piece of work. C-3 only the
          quick fix (a failed delivery is logged, not a crash); real
          mail stays in step 5. Then the `String.to_integer` pages
          above.
          C-2 (the vendor dashboard, the admin artist list and the
          public artist list crashed on a profile saved only up to
          step 1, whose `medium` is nil): *DONE* 2026-11-27. Every
          page that shows mediums (those three and the public artist
          page) now uses `CustomComponents.mediums/1`, which always
          gives a list (`bio` was already handled everywhere). Tests
          make the profile through the real step 1 of the form. The
          other pages a half-registered vendor can reach (orders, new
          work, new collection, profile, preview, messages) were
          checked and open fine. From its code review: the admin form
          can't save a half-registered profile; left for #46 (decided
          2026-11-27).
          C-3 (every page that sends mail crashed on the deployed
          site): *DONE* 2026-11-27, the quick fix. Every email now goes
          through `Mailer.send_email/3`, which catches a failed,
          raising, throwing or exiting send, logs an error and returns
          `{:error, reason}`. The log line has a fixed name for the
          kind of email, the user's or order's id, and the kind of
          failure only: never the email's text (it holds log-in
          links), its subject (some name an artist) or the mail
          service's reply (it may repeat the address). A link that
          wasn't sent has its token deleted again. Registration
          says the account was created but the email couldn't be sent;
          "Log in with email" shows the same message either way (so it
          no longer reveals which addresses have accounts); the
          settings page says the confirmation email couldn't be sent;
          completing a pickup just carries on. Nothing is hidden on the
          deployed site (developer's choice): real mail comes in
          step 5. Tests: `test/artsy_neighbor_web/mail_failure_test.exs`
          swaps in a mailer that fails. Also fixed: the red
          FunctionClauseError from the settings page in the test
          output, and, from the code review, the log-in page's
          notice about the dev mailbox, which showed on the deployed
          site with a dead link (now only with `:dev_routes`).
          The `String.to_integer` pages listed above: *DONE*
          2026-11-27. Ids go through `Params.parse_id/1`, star ratings
          through the new `Params.parse_stars/1` (1 to 5, else nil);
          a forged one is ignored, or gets the page's usual "Could
          not…" message. The review page of the works also ignores a
          real product id that isn't one of the order's (it used to
          crash on it). The admin product page's photo arrows no
          longer divide by zero on a product with no photos, and a
          forged photo index wraps around. Each of the six pages has a
          catch-all `handle_event` (logs the event's name, shows
          "Something went wrong. Please reload the page."), as the
          conversation pages have. Tests:
          `test/artsy_neighbor_web/live/forged_events_test.exs`,
          `test/artsy_neighbor_web/params_test.exs`.
          From its code review (fixed in the same commit): a number
          sent as a number, not text, crashed the photo index on the
          admin product page and, the same way, the public product and
          artist pages (new `Params.parse_integer/1`); review text that
          wasn't text crashed the three review pages (new
          `Params.parse_text/1`; the text stays as it was); deleting a
          vendor review that isn't there crashed the order page; the
          admin artist form crashed on an unknown upload ref (fixed in
          `PhotoUploads.cancel_photo/3`, so for every photo form) and
          on fields that weren't a map. And an id in these six pages'
          addresses too big for the database gave a 500 error page:
          now the 404 page (new `Params.parse_id!/1`), or on the admin
          product page "Product not found".
          Not done here: `Products`' `with_category`/`with_collection`,
          which parse `?category_id=` / `?collection_id=` with
          `String.to_integer`: done in C-5. Also left: other forms
          still crash on a hand-made `validate`/`save` whose fields
          aren't a map (`"product" => "x"`): the vendor product and
          profile forms, the admin product and category forms,
          registration. Fix with C-5: an `is_map` guard on each, plus
          a catch-all `handle_event`.
          Audit step 5, agreed 2026-11-27: C-4, then C-5, then C-6
          (with C-7 folded in), one commit each.
          C-4 (too-long text crashed the save): *DONE* 2026-11-27.
          Every text field people type now has a limit in its
          changeset, and the form boxes have the same `maxlength`
          (each schema's `max_length/1`, so the two can't drift).
          Limits: names 200, street 200, apt 100, email 160, links
          255, announcement 254 (was 100; her choice, it fits the
          column), each medium 50 and at most 20 of them; product
          details 4,000, materials 500, price at most $50,000 (her
          choice), width/length/height at most 10,000; pick-up
          address 255, date and time 100, instructions 500 (now a
          text column: the form fills them from the vendor's saved
          note, which allows 500, so a long note crashed Send); at
          most 99 of one work in an order, and a total too large for
          the column is refused. Test `text_lengths_test.exs` (now `typed_text_test.exs`) puts
          too-long text into every text field of every form's
          changeset, so a new field is checked too; and emoji (one
          letter, several code points) into every short-text field,
          since Postgres counts code points: the limits on those
          count code points too. Dev data was within all limits;
          existing rows over a limit (none known) would only get an
          error on their next save, and an order item already over
          99 can still go down (the limit is checked only where a
          quantity goes up).
          From its code review (fixed in the same commit): the code
          points above; an order over 99 of one work was stuck; the
          product page's "Request to buy" had no message for the
          limit; the Schedule Pick-up form saved the default
          pick-up info before the order had accepted it, and
          without the 500 check on the note; the mediums box had no
          `maxlength`.
          C-5 (odd addresses crashed the list pages): *DONE*
          2026-11-30. The works page, an artist's Shop tab, the
          artists page and the admin works list now keep only the
          filters they can use (new `Params.clean_filters/2`, with
          rules per page: a search is text with null characters
          taken out, cut to its first 100 code points
          (`Params.parse_search/1`), an id must pass
          `parse_id`, a sort must be one the form offers; empty
          values are left out); anything else is ignored, as if it
          weren't in the address. The form gets the cleaned filters
          too (a map in it would crash the page), and so does the
          filter event before `push_patch` writes the new address (a
          forged list holding a map crashed it). Second line of
          defence in the contexts: `Products`' filters ignore an id
          that can't be real (also one too big for the database; an
          integer id works too), a search that isn't text, and take
          null characters out; a sort by a table the query didn't
          join falls back to title order; `filter_artists/1` ignores
          what isn't text and takes null characters out. The unused
          "collection" sort is gone. Test
          `odd_query_strings_test.exs`. Not changed: `%` and `_` in a
          search still work as wildcards (no crash, just a broader
          match); bytes that aren't valid text in an address get
          Plug's 400 page before the page sees them.
          From its code review (fixed in the same commit): the forged
          filter events above, the 100 limit counted letters (one
          letter can carry thousands of accents), and the contexts'
          second line of defence had gaps (too-big ids, integer ids,
          null characters, the artist sort on the Shop tab's query).
          Also found: `return_to` / `return_label` crash five pages
          and lead off-site — that is S-12, next.
          S-12 (`return_to` / `return_label` used as given): *DONE*
          2026-11-30. Every page with a "Back to ..." link reads it
          through `Params.parse_back_link/1`, never from the params.
          `return_to` must be a path on this site
          (`parse_return_to/1`: starts with one `/`, then not `/`;
          only visible ASCII characters, so no space, tab, line break
          or non-ASCII character, and no backslash: browsers drop
          some, so "/<tab>/elsewhere" would become "//elsewhere");
          else no Back link. The label must be one of our own
          (`Params.back_labels/0`, e.g. "Artist Dashboard"), else
          none: a made-up link could otherwise put any text on our
          pages. A page that links with a new `return_label` must add
          it to that list; `back_labels_test.exs` finds every one in
          the code and fails if it's missing. Used by the artist page
          (also for what every tab link carries along: a label only
          with a good `return_to`, `preview` only as "1"), the
          product page, the vendor profile form and the report form
          (which now goes home instead of crashing after the report
          was saved). The admin category form already took only
          "show"/"index"; the login return path is set by the server.
          Test `return_to_test.exs`. From its code review (fixed in
          the same commit): the label was any text (now our own list,
          which also settles an empty label and one cut mid-letter),
          the doc promised more than the check did, a refused
          `return_to` left its label in the tab links, and four pages
          repeated the two checks (now `parse_back_link/1`).
          Forms that crashed on fields that weren't a map: *DONE*
          2026-11-30. The vendor product, profile and collection
          forms, the admin product and category forms, registration,
          log-in ("email me a link"), settings, the confirmation page
          and the conversation page's message box and pick-up form
          check that their fields are a map (`when is_map`), and each
          page has a catch-all `handle_event` (also the artist page,
          e.g. a collection chip without an id). Every catch-all, old
          and new, now goes through `ArtsyNeighborWeb.UnexpectedEvent`
          (`reply/3`): "Something went wrong", and one log line with
          the page and the event's name, cut to 100 letters (the name
          comes from the browser too). Also found: a map *inside* a
          field (`"title" => %{...}`) crashed the page when the form
          put it back into its box, and a null character in saved
          text made Postgres refuse the save (a crash). New
          `Params.form_fields/1` keeps only text or lists of text and
          takes null characters out; all the forms above and the
          admin artist form run their fields through it. The profile
          form's last step has no fields, so a save without
          `"artist"` is still the real one. Test
          `forged_form_fields_test.exs`. From its code review (fixed
          in the same commit): log-in, settings, confirmation and the
          conversation page were added above; the artist page's "Send
          message" crashed for a logged-out visitor (S-15); choosing
          an artist on the admin product form threw away what was
          typed; the admin product edit page's id now goes through
          `parse_id!` (404); catch-alls logged event names of any
          length.
          Null characters in the rest of what people type: *DONE*
          2026-11-30 (her decision: before C-6 + C-7). New
          `ArtsyNeighbor.TypedText.remove_null_characters/1`, called
          right after `cast` in every changeset that takes typed text
          (the 16 in C-4's list, `User.email_changeset` added, and
          `ConversationEvent.status_change_changeset`, whose pick-up
          body holds what the vendor typed): plain text, lists of
          texts and maps of texts lose their null characters, with no
          error (only a hand-made event sends them). So messages,
          reviews and the report reason now save. C-4's test is now
          `typed_text_test.exs`: the same list of changesets, and a
          null character in every text field of each. A new changeset
          for a form needs a line there and the call after `cast`.
          `Params.form_fields/1` still takes them out too (it also
          protects lookups that aren't saves, like the log-in email).
          From its code review (fixed in the same commit): text left
          with only null characters becomes nil, as an empty box does
          (it was saved as "", and an empty optional link was refused
          as a bad link); a map's keys are cleaned too; only fields
          whose type is text are touched (raw bytes keep their zero
          bytes); the CLAUDE.md rule no longer asks a length limit of
          server-built text like the pick-up event's body (its parts
          have limits). Checked, already fine: an address of only a
          null character gets "Pick-up address is required." (the
          page's `form_fields/1` runs before that check).
          C-6 + C-7 (order changes from stale data, and the
          complete-purchase page's outdated total): *DONE* 2026-11-30.
          Every change to an existing order now goes through
          `Orders.with_locked_order/4`, like Products'
          `with_locked_product`: it locks the order's row
          (`FOR UPDATE`) first in the transaction, reads it and its
          items again, checks the role on that row, and the change
          decides from it, never from the struct the page passed in.
          So complete-vs-cancel, a double confirm, and two item
          changes at once can no longer contradict or overwrite each
          other: the second one sees the first's result
          (`{:error, :wrong_state}` if the order is no longer open).
          The conversation is told only after the commit. The
          `do_*` functions are now plain steps inside that one
          transaction (no Multi inside it). `complete_pickup/3`
          takes the order as the buyer saw it and refuses with
          `{:error, :order_changed}` if its works, quantities,
          prices or total now differ (her choice in the code
          review: not the total alone, which missed a swap of two
          works of the same price); the page then shows the order
          as it is now and asks the buyer to check and press again.
          Tests in `orders_test.exs` (stale orders passed on
          purpose; true same-moment races can't be tested in the
          sandbox, one connection per test) and `complete_test.exs`.
          From its code review (fixed in the same commit): the
          complete page reads the order for its "status: …" message
          only after Orders refused (read before, it could show the
          old status); "Request to buy" starts a new order if the
          open one was cancelled at that very moment (it showed
          "Something went wrong"); a deadlock with an admin's hard
          delete of a work in the order, or of its artist, now gives
          `{:error, :busy}` ("please try again") instead of a crash
          (her choice; very rare, hard deletes are admin/testing
          only). None of these three can be tested: each needs two
          things at the very same moment.
          Not done: the works in an order are read without a lock (a
          work paused at the moment it's added gives the same result
          as one added a moment earlier, which is allowed). Left for
          later (closer to C-12): "Request to buy" pressed twice at
          once can make two orders. (*2026-12-02:* C-12 itself, the
          crash when a conversation is made twice at once, is fixed
          for buyer–artist conversations, in S-6 commit 2; the two
          orders remain.)
          NEXT: audit step 6 (S-5 to S-9, privacy leaks and missing
          limits, before testers).
   - *Audit step 6, S-5 to S-9 (started 2026-11-30).* Her decisions:
     four commits, in this order.
     1. S-5 + S-7: vendors see a buyer's **username** everywhere
        (dashboard, sales list, sale page, review-request email); the
        email stays for the platform's own use. The report page names
        a buyer by username, and `/flag/buyer/:id` works only for a
        vendor who has an order from that buyer **or has ever had a
        message from them** (her change: one can harass without
        ordering; no time limit; deleted messages count), with a
        report link in the vendor's view of a conversation too.
        *Done 2026-11-30:* the username is read from the buyer's row
        (preloaded), not copied onto the order, so the future "forget
        me" (#9) blanks it everywhere. `Order.buyer_email` is still
        saved, for the platform's use only. Anyone else opening
        `/flag/buyer/:id` gets "We couldn't find that to report." (as
        for an id that doesn't exist). The rule is
        `Reviews.may_report_buyer?/2`. Tests:
        `buyer_privacy_test.exs`, `flag_live/new_test.exs`,
        `reviews_test.exs`, `conversation_live/show_test.exs`.
        From her /code-review (fixed in the same commit): every kind
        of report subject now has a "may this person report it" rule
        (`Reviews.may_report?/2`: a hidden artist, a draft work or a
        review not yet public opens only for someone who can already
        see it), since the page's title alone leaked names; the
        conversation's report link shows only when the page will
        open (and appears with the buyer's first message); both
        review-request emails go to the current address from the
        user row; the dashboard's 3 recent sales are limited in SQL
        (`Orders.list_recent_orders_for_artist/2`).
        *Then, own small commit (2026-11-30):* orders no longer copy
        `buyer_email`/`vendor_email`; the two columns are dropped
        (migration `20261130120000`), as nothing read them. Placing an
        order also no longer looks up the vendor's user row, which
        crashed for a profile with no owner (one an admin made). Such
        an order is now refused (`{:error, :no_owner}`, her choice);
        the work's page says "Sorry, this artist can't take orders on
        the site yet."
     2. S-9: at most **10 photos per work** and **10 per artist
        profile**, checked in the context before a row is made, and
        shown in the form.
        *Done 2026-12-01:* `Products.max_photos_per_work/0` and
        `Artists.max_profile_photos/0` (10 each, admins too).
        `create_product_image/3` and `create_artist_image/2` count the
        photos under the work's / profile's lock and refuse with
        `{:error, :too_many_photos}`. The picker says "You can add N
        more photos (10 at most)", counting the photos already picked
        too (a photo refused when checked takes no place), and when the
        stored photos fill the room it's hidden behind a sentence
        saying to remove one first (or how many, for older data over
        the limit). If more photos are picked than fit, the line says
        how many to remove and Save stores none
        (`PhotoUploads.start_processing/3`, which now takes a map with
        `stored_count` and `max_photos`). The picker isn't disabled
        when only the picked photos fill the room: a disabled file
        input stops the uploads still under way. Two saves at once
        (two tabs): the context refuses the extra photo, which shows as
        refused with advice to remove it (not "try again"), and its
        stored files are deleted. `create_artist_image/2` also refuses
        a `:removed` profile (`:artist_removed`, admins too: it takes
        no scope) and returns `:not_found` for one deleted meanwhile.
        Sample data writes its rows directly (few photos, so no check).
        Tests: `products_test.exs`, `artists_test.exs`,
        `vendor_product_form_test.exs`, `vendor_profile_form_test.exs`.
     3. S-8: a `:removed` artist is shut out of `/vendor` (a plain
        "your profile has been removed, please contact us" page).
        Removing an artist also **cancels their open orders**, with a
        system message to each buyer (not undone by a restore).
        Non-`:active` users can't log in and their sessions end; an
        `Accounts` function to suspend/remove a user (console for
        now, admin button in step 4).
        *Plan agreed 2026-12-02 (her answers), two commits:*
        **Commit A (artists).** The `/vendor` guards (plug
        `require_vendor_user` and `on_mount(:require_vendor)` in
        `user_auth.ex`) send a `:removed` artist to a new plain page
        `/vendor/removed` ("Your artist profile has been removed from
        the site. If you think this is a mistake, please contact us."
        — no contact address yet, step 5). The rest of the site works
        for them as an ordinary user (browse, buy, own orders as
        buyer). Their vendor conversations in `/messages` become
        **read-only** (can read, sending refused with the "removed"
        message) — for `:removed` only; an `:inactive` artist (hid
        their own profile) still messages buyers.
        `Artists.soft_delete_artist/1` also cancels every
        `:requested`/`:confirmed` order of the artist, in the same
        transaction, each with a system event in the order's
        conversation announced after the commit, e.g.
        "<platform> cancelled the order for Heron at dusk — CA$180,
        because the artist's profile was removed from the site." A
        restore doesn't bring the orders back.
        **Commit B (users).** `Accounts.get_user_by_session_token/1`
        only accepts `:active` users (so a suspended/removed user is
        logged out at the next page load); password and magic-link
        login refuse them, and no login email is sent to them. With
        the correct password, a suspended/removed user is told "Your
        account has been suspended. Please contact us if you think
        this is a mistake." (only after the right password, so it
        reveals nothing); a wrong password stays "Invalid email or
        password"; the magic-link page says the usual "If your email
        is in our system…" and sends nothing. New
        `Accounts.suspend_user/1`, `soft_delete_user/1` (status
        `:removed`), `restore_user/1`: each deletes the user's session
        tokens and returns them so open pages are disconnected
        (`UserAuth.disconnect_sessions/1`, as the password change
        does). A user who is also an artist: **removing** the user also
        removes the profile (`soft_delete_artist/1`, so open orders are
        cancelled); **suspending** hides it (`:inactive`, works
        `:unavailable`) and also cancels open orders; restoring the
        user brings neither back (the artist re-activates themselves).
        Console-only for now, through `ArtsyNeighbor.Release` functions
        taking an email and saying what they did, written up in
        `docs/deploy.md` §6; admin button in step 4. Update the User
        note in `CLAUDE.md` (no longer schema-only).
        *Commit A done 2026-12-02:* `UserAuth` guards send a `:removed`
        artist to `VendorLive.Removed` (`/vendor/removed`, in the
        logged-in session; anyone else opening it goes on to `/vendor`).
        `Artists.soft_delete_artist/1` archives the works, then locks
        and re-reads the artist, and cancels the open orders through
        `Orders.cancel_open_orders_of_removed_artist/1` (now
        `cancel_open_orders_of_artist/2`; orders locked,
        events announced after the commit via
        `Orders.announce_order_events/1`). Added: `create_order/4` takes
        a share lock on the artist's row and requires `:active`, so an
        order placed at the moment of removal can't stay open.
        *Her decisions on the review of commit A (2026-12-02):* a removed
        artist can change **nothing**, also from a page opened before
        the removal (checked on the database row, never the page's
        copy): no messages sent or deleted
        (`Conversations.create_message_event/4`, `soft_delete_event/2`),
        no profile fields, onboarding, photos or pick-up defaults
        (`Artists`, "Removed profiles": `update_artist`,
        `save_onboarding_progress`, `swap_image_positions`,
        `delete_artist_image`, `update_pickup_defaults`), no order
        actions as vendor (`Orders.refuse_removed_vendor/2`), no review
        of a buyer written, changed or deleted, no report of a buyer
        (`Reviews`). All give `{:error, :artist_removed}`. An open page
        stays open (her choice), it just can't change anything; its
        delete buttons on messages stay drawn until reload (they're in a
        stream) but are refused. Admins: the admin form still edits and
        restores a removed profile (`Artists.update_artist_any_status/1`
        via `AdminArtists.update_artist/2`), but its photo changes are
        refused until the profile is restored (as for adding photos).
        Also fixed: a dashboard opened before the removal could turn
        the removed profile into `:inactive` (`deactivate_artist/1` now
        decides from the locked row; was the "deactivate TOCTOU"
        finding). The **buyer** may still write to a removed artist, but
        the conversation shows a warning banner ("This artist's profile
        has been removed from <platform>, and they can't reply here any
        more. Please be careful: don't send them money or personal
        details, and don't arrange to meet them. If anything about this
        worries you, please contact us.") and their list of
        conversations says "Profile removed — please be careful".
        *From her /code-review (10 findings, all fixed in the same
        commit):* one lock order everywhere, **the artist first**
        (`Products` took the work first, which could deadlock with a
        removal either way round); "is it removed?" read under a shared
        lock in `Conversations`/`Reviews`
        (`Artists.removed_with_share_lock?/1`), so a write can't slip in
        just after a removal; a report of a buyer is refused at submit
        too (`Reviews.create_flag/1`); the admin form restores a removed
        profile before saving photos (restore + photo + activate in one
        save); open conversation pages hear about the removal at once
        (`Conversations.announce_artist_removed/1`: buyer's warning,
        vendor's notice); no review dot for a removed artist; an admin
        who is also the removed artist still acts as an admin on orders;
        the dashboard says "removed" before "add a photo"; the admin
        index no longer crashes if a removal fails;
        `cancel_open_orders_of_removed_artist/1` written down in
        CLAUDE.md as the one scope-less order change.
        Tests: `orders_test.exs` ("removing the artist", "a removed
        artist and orders"), `artists_test.exs` ("a removed profile
        can't be changed"), `conversations_test.exs`, `reviews_test.exs`,
        `admin_artist_form_test.exs`, `removed_artist_test.exs`. The
        lock order itself has no test (the test database runs each test
        in one connection, so two transactions can't wait for each
        other there).
        *Commit B done 2026-12-02.* As planned, plus her answers that
        day: a suspended or removed user's open orders **as a buyer**
        are cancelled too ("…, because there is a problem with the
        buyer's account."); a suspended artist's orders say "…, because
        there is a problem with the artist's account." (neutral, her
        wording); and `Artists.activate_artist/1` /
        `restore_artist/1` refuse a profile whose owner's account isn't
        `:active` (`{:error, :owner_not_active}`, shown in words on the
        admin artist pages). Also added: `Orders.create_order/4` reads
        the buyer's row under a share lock and refuses a non-`:active`
        buyer, so a page opened before the suspension can't slip an
        order in after the buyer's orders were cancelled.
        `Accounts.suspend_user/1` / `soft_delete_user/1` work in three
        steps, each saved on its own (status + tokens deleted; artist
        profile; orders as buyer), so the artist's row is still locked
        first and buyers are told after each commit; if a later step
        fails (or crashes), the tokens still come back
        (`{:error, reason, tokens}`) so the pages are closed, and
        running it again finishes the job. Pages to
        disconnect: the caller passes the tokens to
        `UserAuth.disconnect_sessions/1` (the console commands do).
        `cancel_open_orders_of_removed_artist/1` became
        `Orders.cancel_open_orders_of_artist/2` (reason
        `:profile_removed` or `:account_problem`), plus
        `cancel_open_orders_of_buyer/1`. Console:
        `Release.suspend_user/1`, `remove_user/1`, `restore_user/1`
        (by email; `docs/deploy.md` §6). *Her request after the
        first draft:* a buyer writing to an artist whose account is
        suspended sees a warning in the conversation ("There is a
        problem with this artist's account, so they can't read or
        answer messages here at the moment. Please be careful: …",
        same advice as for a removed profile) and "Account problem —
        please be careful" in their list; the rule is
        `Artists.warning_for_buyers/1`, open pages hear of it at once
        (`Conversations.announce_artist_removed/1` became
        `announce_artist_changed/1`, also sent on suspend and
        restore). Not done: the suspended user's reviews and messages
        stay visible.
        *From her /code-review (6 findings, all fixed in the same
        commit):* tokens deleted with the status and returned also on
        a later failure (above); `restore_artist/1` locks and re-reads
        the artist, then reads the owner under a share lock (as does
        `activate_artist/1`), so a removal of the account at the same
        moment can't leave a removed user with a restored profile;
        `restore_user/1` deletes the old tokens in its own transaction
        (a log-in just after the restore stays); the log-in page tells
        a removed account "Your account has been removed. Please
        contact us if you think this is a mistake." (a suspended one
        keeps "suspended"); the console commands say when the user
        was deleted meanwhile; a moduledoc's file name fixed.
        Tests: `user_suspension_test.exs`, `release_users_test.exs`,
        `user_session_controller_test.exs`, `login_test.exs`,
        `confirmation_test.exs`, `user_auth_test.exs`,
        `admin_artist_form_test.exs`, `suspended_artist_test.exs`.
        NEXT: S-6 (rate limits).
     4. S-6: rate limits with the **Hammer** library (ETS, fine for
        one Fly machine; client IP from `fly-client-ip`): log-in
        attempts and login emails per address and per IP,
        registrations per IP, messages / reports / new conversations
        per user, and **100 photos per account per hour**.
        *Noted 2026-12-01:* the photo limit must count photos
        **checked on pick** (`PhotoUploads` start_checking), not only
        photos saved: checking is the costly part (CPU, ~400 MB, one of
        two Limiter slots), and pick → ✕ → pick again never saves
        anything, so a limit on saves alone wouldn't stop it.
        *Plan agreed 2026-12-02:* all numbers in one module,
        `ArtsyNeighbor.RateLimit` (easy to find and change), checked by
        the pages / the log-in controller (where the IP is known). The
        client IP: a plug in the `:browser` pipeline works it out
        (`fly-client-ip` only where configured, i.e. on Fly; the
        connection's address elsewhere) and keeps it in the signed
        session, where LiveViews read it. An address is counted before
        it's looked up, so a refusal doesn't tell whether an account
        exists. Refusals log the kind of limit (and user id), never an
        email or IP. Counts live in memory: a restart resets them.
        Each counter's window starts at its first attempt (Hammer's
        `:fix_window_per_key`; chosen while building it: "try again
        in N minutes" is then exact, and the tests can't hit a window
        boundary). Limits:
        - password log-in: 10 / 15 min per address (per address and
          IP after her review, see below), 50 / 15 min per IP
          (generous: libraries, seniors' centres share one IP);
        - "email me a log-in link": 3 / 15 min per address (likewise),
          20 / hour per IP;
        - email-change emails: 3 / 15 min per user;
        - registrations: 5 / hour per IP;
        - messages: 20 / minute and 300 / day per user (not system
          messages);
        - new conversations (also via "Request to buy"): 20 / hour per
          user;
        - reports: 10 / hour per user;
        - photos checked on pick: 100 / hour per account.
        Two commits: (1) Hammer, client IP, log-in / login emails /
        email change / registration; (2) messages, conversations,
        reports, photos.
        *Commit 1 done 2026-12-02:* `ArtsyNeighbor.RateLimit` (the
        table `@limits`; `check/2`, and `check_without_counting/2` +
        `record/2` for registration, where only accounts made count),
        `RateLimit.Counter` (Hammer), `ArtsyNeighborWeb.Plugs.ClientIp`
        (`:client_ip_header` set in `runtime.exs` for prod). A password
        change logs in again without being counted. Tests get their
        own IP each (`ConnCase.unique_ip/0`). Tests:
        `rate_limit_test.exs`, `client_ip_test.exs`,
        `rate_limits_test.exs`.
        *From her /code-review (8 findings, all fixed in the same
        commit):* an address is kept only as its SHA-256 fingerprint
        (a very long typed address can't fill memory); a refused
        attempt counts nowhere (so retries while refused don't use up
        other counters or memory); a stranger can't lock someone out
        with a few tries: the tight limits are now per **address and
        IP** (password 10 / 15 min, links 3 / 15 min), plus a high
        ceiling per address from anywhere (password 50 / hour, links
        10 / hour); per IP unchanged. Someone determined, with many
        IPs, can still block an address for a while by going over the
        ceiling (accepted; with links, the owner still gets the
        emails and can use them). Email-change emails count only when
        sent (failed sends on the preview don't end in "too many").
        One log warning when a counter fills, none for the refusals
        after it. A LiveView with no IP in its session (page opened
        before the deploy, or no cookie) asks the visitor to reload
        instead of sharing one "unknown" counter (no test: a test
        page always gets the IP). The log-in controller sends a
        request with a field missing or not text back to the log-in
        page instead of a 500 (was already so before S-6). The `&`
        shorthand in the login link replaced with `fn`.
        *Commit 2 done 2026-12-02:* messages (20 / minute, 300 / day
        per user, only messages sent count; a refused one stays in the
        box), new conversations (20 / hour per buyer, through
        `Conversations.open_conversation_with_artist/2`, used by the
        artist page and the work page's "Send message" / "Request to
        buy"; opening an existing one doesn't count; her decision:
        adding a work to an existing open order has no limit), reports
        (10 / hour, only reports sent count), photos (100 / hour per
        account, counted in `PhotoUploads` when checking starts; over
        the limit the photo gets "Try again" with how long to wait,
        and the photos queued after it too, unchecked). The refusal
        sentences moved into `RateLimit.refusal_message/2`, beside the
        numbers (also those of commit 1). `find_or_create_conversation/2`
        stays without a limit (tests, sample data). Tests in
        `rate_limit_test.exs`, `rate_limits_test.exs`.
        *From her /code-review (7 findings, all fixed in the same
        commit):* the "message still in the box" notice is cleared
        once a message goes through; a photo counts once, when its
        check really starts (Try again after a problem on our side
        doesn't count it again; `counted` / `over_limit` on the photo);
        a photo over the limit gives a clock time ("from 3:45 PM")
        rather than "in 12 minutes", which went stale, and the red box
        says "Press Try again next to it at the time it says"; new:
        **order changes** that post to the conversation and can be
        repeated (pick-up scheduled or cancelled, works added, removed
        or their number changed, in `ConversationLive.Show`) count
        towards `:order_change`, 60 / hour per user (was pre-existing:
        they could flood a conversation); messages, reports and new
        conversations are counted **before** they're saved, but only
        once they pass the form's own checks, so several sent at the
        same moment from several pages can't slip past the limit
        (was: counted after saving); "Request to buy" first checks
        that the work can be ordered (`Orders.check_orderable/1`), so
        a click that can't lead to an order leaves no empty
        conversation; and audit **C-12** fixed for buyer–artist
        conversations: `Conversation.changeset/2` declares the unique
        index and `find_or_create_conversation/2` uses the
        conversation made at the same moment instead of crashing
        (`get_or_create_system_conversation/1` still returns the
        error, as the audit noted). Added `RateLimit.reset/2` (console:
        let someone in again; tests).
     5. *Added 2026-12-02 (developer's decision): right after S-6;*
        *moved 2026-12-03 (her decision): after the next security fix
        instead, since it needs downloads (done at home).*
        **Update the dependencies with security advisories.** `mix
        deps.get` (while adding Hammer) reported:
        - HIGH: `phoenix` 1.8.16 (EEF-CVE-2026-129344, -128361),
          `ex_aws` 2.7.0 (-59698 `..` in S3 keys, -59697), `ex_aws_s3`
          2.5.9 (-63583), `db_connection` 2.10.2 (-133555);
        - MEDIUM/LOW: the other `ex_aws` / `ex_aws_s3` ones (key and
          header injection), `phoenix_live_view` 1.2.13 (-126334),
          `plug` 1.20.3 (-120287, multipart length), `idna` 7.1.0
          (-117678).
        Newer versions exist for most (phoenix 1.8.17, LiveView
        1.2.15, ex_aws 2.8.3, ex_aws_s3 2.6.1; see `mix
        hex.outdated`). To do: read each advisory (osv.dev) and check
        whether it touches how we use the package (e.g. our S3 keys
        are made by `Images`, never typed), update with
        `mix deps.update`, read the changelogs for breaking changes
        (ex_aws_s3 2.6 is a minor version up), run precommit and the
        prod compile, and try photo upload and delete on dev and on
        the Fly preview (Tigris). One commit, on its own.
        *Done 2026-12-03 (checked: photo upload and delete on dev
        and on the Fly preview with Tigris):* updated phoenix
        1.8.17, phoenix_live_view 1.2.15, plug 1.20.4, db_connection
        2.10.3, ex_aws 2.8.3, ex_aws_s3 2.6.1, swoosh 1.30.0 (which
        allows idna 8.0.0). Mix also updated what they depend on
        (bandit 1.15, finch 0.25, igniter 0.9, lazy_html 0.1.16 and
        smaller ones). How the advisories touch us: the two that
        reach this site are `plug` (anyone could send a multipart
        request that uses up memory) and LiveView (a hand-made join
        message skipped the `live_session` `on_mount` checks; the
        attacker needed a page loaded while logged in, and most of
        our pages would crash without `current_scope`). The others
        need an attacker to choose S3 bucket names, keys, tags or
        metadata (ours come from settings and `Images`), use
        Presence or binary channel broadcasts (we use neither), or
        decode untrusted terms (our one `binary_to_term` reads our
        own `.owner` file). Changelogs: nothing breaking for us;
        LiveView now raises on a patch to a page without
        `handle_params/3` (all our patching pages have one).
        *The rest, no advisories, done 2026-12-03 (separate commit):*
        ecto + ecto_sql 3.15, postgrex 0.23, gettext 1.1,
        `argon2_elixir` 5.0 and `image` 0.75 (changed in `mix.exs`),
        which brought `vix` 0.44 and `color` 1.0; `comeonin` is gone.
        Changelogs read: argon2 5.0 is the same code without
        comeonin (`hash_pwd_salt`, `verify_pass`, `no_user_verify`
        unchanged, same settings, so old password hashes still
        work); image 0.74/0.75 changed functions we don't use
        (`Image.exif` now says `:no_exif`, our test only expects
        an error); ecto's `validate_length` now counts codepoints by
        default (we already said so); ecto_sql now refuses unknown
        column options in migrations (all ours ran again on a fresh
        test database). `vix` 0.44 moved streaming saves onto
        their own threads and added `Vix.Vips.allow_loaders/1`
        (see the follow-up under S-11 below). Later:
        `mix deps.get` shows advisories every time; a regular check
        (`mix hex.audit` / `mix deps.audit` in precommit) is S-17.
     6. *DONE 2026-12-03:* **S-10, dev-only files in the Docker
        image.** `fly deploy` sends the project folder as it is on the
        Mac, so everything under `priv/` went into the image, and
        anything under `priv/static/images/` can be downloaded by name.
        `.dockerignore` now leaves out `priv/static/images/` except
        `site/`, `seed/` and the five category pictures the sample
        categories use (`cat-painting`, `cat-sculpture`, `cat-jewelry`,
        `cat-sewing`, `pottery-cat`, named one by one), plus
        `priv/static/notes/`, `priv/table-definitions/` and every
        `.DS_Store`. The six original seed artists' works used loose
        pictures from `priv/static/images/` (mug, necklace, paintings,
        sweater, pottery-cat): moved (pottery-cat copied, the category
        still uses it) into `images/seed/old/`, and a test in
        `sample_data_test.exs` now checks that every sample photo is
        under `images/seed/`. Checked by exporting the build context
        with Docker (images 67 MB → 18 MB). Also fixed (her
        /code-review): the favicon link pointed at
        `/images/favicon.ico`, which doesn't exist; it now uses
        Phoenix's default `/favicon.ico` until the real one (step 1).
        Checked in the deployed image 2026-12-03 (`docs/private/`
        deployment plan, step A.6): only the five category pictures,
        `seed/` and `site/` under `images/` (plus Phoenix's
        fingerprinted copies), no `notes/` or `uploads/`, and all 111
        sample photos found by the running site. Building from a clean `git clone`
        (the audit's other idea) not done: it would change the deploy
        steps.
     7. *DONE 2026-12-03:* **S-11, libvips parsed any format before
        our format check.** `Image.open/1` lets libvips pick a reader
        from the file's content, so an SVG or PDF named `photo.jpg`
        went through librsvg / poppler before `check_format/2` refused
        it. The Dockerfile now sets `ENV VIPS_BLOCK_UNTRUSTED=1`:
        libvips then refuses every format it marks as unsafe for files
        from strangers (SVG, PDF, ImageMagick, JPEG 2000, JPEG-XL,
        OpenEXR, scientific formats). Ours (JPEG, PNG, WebP, TIFF,
        HEIC/AVIF) aren't among them. GIF and libvips' text "matrix"
        format are still read before our check refuses them (small
        readers, libvips trusts them), so `check_format/2` stays
        needed. `vix` 0.42 has no call to block single readers, so the
        narrower "allow only our five" isn't possible from Elixir.
        *Follow-up, noted 2026-12-03:* `vix` 0.44 (updated the same
        day) has `Vix.Vips.allow_loaders/1`, which blocks every
        reader except the formats given (call it once at startup).
        That would also block GIF and the "matrix" reader, and work
        without the environment variable. *Done 2026-12-09, see
        step 8 item 4 below.*
        libvips reads the variable when it starts, from the real
        environment: `System.put_env` doesn't reach it (it changes
        only Erlang's own copy), so on the Mac it's
        `export VIPS_BLOCK_UNTRUSTED=1` in `~/.zshenv` (README; not
        `~/.zshrc`, which only typed-into terminals read). Until
        2026-12-09 (item 8.4 replaced them): without it
        the `:untrusted_blocked` test was skipped with a note; with it
        the test ran and failed if libvips didn't block.
        `Images.untrusted_formats_blocked?/0` asked the SVG reader
        directly and counted only "operation is blocked" as blocked. It
        was checked by that test and by `Release.image_support/0`
        (on Fly with `rpc`, so the running site's libvips is asked),
        which runs both its checks and then fails if either did
        (`docs/tigris.md` §5). Checked in the Docker image built on
        the Mac. From her /code-review (6 findings, all fixed in the
        same commit): `~/.zshenv`, the stricter check, the test
        decided by the variable, `rpc`, both checks always run, and
        the list of what's still read corrected.
     8. *Agreed 2026-12-04 (her order):* audit step 7, "the rest",
        starting with:
        1. *DONE 2026-12-04:* **C-10:** the admin product list
           (`Products.filter_products_all_status/1`) joined the
           category with an inner join, so a work whose category was
           hard-deleted was missing there (the public list uses a left
           join). Now a left join; the list shows such a work as
           "No category" (its row read `product.category.name`, which
           would have crashed).
        2. *DONE 2026-12-04:* **C-9:** a conversation showed only its
           newest 50 events, with no way to reach older ones. Now a
           "Show earlier messages" button above the list adds the 50
           before, as often as needed
           (`Conversations.list_events_page/3`, which pages by
           `(inserted_at, id)` together, since `inserted_at` has
           whole seconds only; it replaced the unused
           `list_events_before/3` and `has_events_before?/2`). The
           list's scroll hook now shows the added earlier messages,
           with the one that was first still in sight below them; it
           scrolls down to a new message only if the reader was at the
           bottom or the message is their own (`data-mine`), and no
           longer jumps when a message is deleted. From her
           /code-review (3 nits, all fixed in the same commit): keep
           the reader's place when the other side writes, make the
           button's effect visible, mark the old plan's functions as
           superseded. Checked in the browser on dev.
        3. **C-8:** the review rules contradict each other (editing
           window 30 vs 14 days, blind reviews, four different "day 14"
           comparisons, the context trusting its callers).
           *Her decisions (2026-12-04):*
           - A review can be edited for 30 days (from when it was
             submitted, as `within_edit_window?/1` already counts),
             on every page. The review pages must let an existing
             review be edited after the 14-day writing window.
           - Editing or deleting one's own review after seeing the
             other side's is fine: no lock.
           - Deleting one's own review must not hide the other side's
             again. Plan: in the visibility queries, a `:removed`
             review still counts as "the other side has written one"
             (soft delete keeps the row).
           - Writing a first review stays limited to the 14 days after
             completion; only editing gets the 30 days.
           - Writing a review again after deleting it counts as
             writing a new one (14 days), not as editing, so deleting
             and re-posting can't get around the 14 days.
           - *Considered the same day and dropped:* a 30-day writing
             window. With one window for writing and for hiding
             (needed so the blind part holds), a one-sided review
             would stay hidden from the public for 30 days. So:
             14 days to write (and hidden for those 14 unless both
             have written), 30 days from submission to edit/delete.
           *Agreed plan (2026-12-04), two commits:*
           - **A, the rules** (*committed 2026-12-04, `dc8b412`*;
             new tests in `review_windows_test.exs` and
             `reviews_test.exs`; tests that meant "window over" use
             `OrdersFixtures.review_window_over_days/0`; her
             /code-review's 5 findings fixed: the pages check the window
             again when a new review is saved, the vendor step goes back
             to the order when the works page won't open, one
             edit-window message, the closing time shown): one window function
             (`review_window_closes_at/1`; `review_window_open?/1`,
             `days_remaining_in_window/1` and the SQL all use it), the
             edit window "until submitted + 30 days"; a `:removed`
             row counts as "has written one" in the public queries and
             on the two private order pages; the review pages let an
             existing review be edited after the writing window;
             unused `review_visible?/3` and `review_status_for_order/5`
             deleted.
           - **B, the context checks for itself** (*implemented
             2026-12-04, not committed yet*): `Reviews` takes the
             scope first (like `Orders`/`Products`, "Who is acting" in
             `reviews.ex`), reads the order and review from the
             database (the review locked), takes the people from the
             scope and order, checks role / completed / windows / the
             work is in the order; the content changeset casts only
             `stars` and `body`; admin delete through an admin scope
             instead of `admin: true` (an admin can delete, not write
             or change). The pages' `create_if_window_open` helpers
             are gone, and they show "Could not save" for a refusal
             they don't name (e.g. a review deleted in another tab).
             Test fixtures insert review rows directly (no rules);
             new `OrdersFixtures.order_item_fixture/2`. Also fixed: the
             vendor's sale page crashed on deleting a buyer review that
             isn't there (a second click) or on an unknown event; it now
             says "Could not delete" / "Something went wrong", like the
             buyer's order page.
             From her /code-review (3 findings, all fixed in the same
             commit): (1) a writer could undo an admin's removal by
             writing the review again within the 14 days. Now an
             admin's delete sets `removed_by_admin` (new column on the
             three review tables), such a review can't be written again
             (`{:error, :removed_by_admin}`), the order pages say
             "Removed by the site's team" and the review pages won't
             offer a form; the reminder badge and the "Reviewed" labels
             count it as done. (2) Two tabs writing the same review:
             the second got "order_id you have already reviewed this
             order"; now `{:error, :already_reviewed}` and a plain
             message. (3) The sale page now parses its address id
             (`Params.parse_id!/1`, 404 for "abc").
             *Her decision (2026-12-04):* after someone deletes their
             review, the pending-review badge and the "Pending" label
             count the order again while its review window is open.
             That is how it should be: they can still write one.
        4. *DONE 2026-12-09:* **S-11 follow-up:** libvips may use only
           the readers of our photo formats. When the app starts,
           `Images.allow_only_accepted_formats/0` (called first thing
           in `ArtsyNeighbor.Application`) calls
           `Vix.Vips.allow_loaders/1` with JPEG, PNG, WebP, TIFF and
           HEIF (HEIC + AVIF); every other reader is blocked, so GIF,
           the text "matrix" format, SVG, PDF, ... are refused when the
           file is opened, before their parsers see it.
           `check_format/2` stays as a second check, and so does
           `VIPS_BLOCK_UNTRUSTED` (Dockerfile, `~/.zshenv`), which
           costs nothing; the `:untrusted_blocked` test tag and
           `Images.untrusted_formats_blocked?/0` are gone (with all
           other readers blocked they no longer tell anything).
           *Her decisions:*
           - **Ultra HDR's own reader (`uhdrload`) is left out**, as
             long as such photos are opened by the plain JPEG reader
             (they are: checked on the Mac, and a test checks it). The
             Mac now behaves like Fly (libvips 8.16 has no Ultra HDR
             reader), the Ultra HDR library never sees a stranger's
             file, and the special Ultra HDR code in `images.ex`
             (`thumbnail_input/2`) went away.
           - **If a format has no reader** in this libvips (e.g. a
             Debian update drops HEIC), the app still starts, with a
             warning in the log, and refuses those photos. If libvips
             can't block readers at all, the app refuses to start.
           - **A bad image never goes live:** `Release.migrate/0`
             (Fly's `release_command`) first runs
             the private `check_images_before_deploy/0`: our five
             readers open and all others blocked, and HEIC decodes. If
             not, it raises, the deploy stops before the migrations, and
             the old version keeps running (`docs/deploy.md` §4.5).
             Private so it can't be run inside the live site with `rpc`
             (it re-blocks the readers, which would disturb an upload).
             *Emergency escape hatch* (her /code-review): a deploy given
             `SKIP_IMAGE_CHECK=1` still runs and prints the checks, but
             a failure only prints a loud warning, so an urgent fix
             unrelated to photos isn't held back
             (`fly deploy --ha=false -e SKIP_IMAGE_CHECK=1`, `docs/deploy.md`
             §6, "Deploying past a failed photo check"). Not tried on
             Fly yet.
             `Release.image_support/0` prints the same lines ("Photo
             readers open: ...").
           On the Mac the tests check the same (a missing reader after
           a Homebrew update fails `mix test`). Checked with a
           throwaway script: the five formats and Ultra HDR open, GIF,
           matrix and SVG don't; `profile_load` (the sRGB colour
           profile `thumbnail` uses) isn't a file reader and stays
           open.
           *Checked on Fly 2026-12-09 (v23):* the release command
           printed "Photo readers open: [:heif, :jpeg, :png, :tiff,
           :webp], all others blocked: OK" and "HEIC decode: OK" on
           libvips 8.16.1, then ran the pending migration; the app
           started with no warning. An iPhone HEIC upload (12 MP) was
           read as `heif` and stored (2.6 s, peak 399 MB, as before);
           she checked it's upright with natural colours, in all three
           sizes, as WebP.
        The audit's other open findings (S-13 to S-18, C-11, C-13,
        C-14, E-1 to E-5) come after these; details in the audit
        (`docs/private/`).
3. **Buyer + vendor features** — artist-page collections and the empty
   "Uncategorized" fix (#13), purchase history (#11), vendor tools and
   product status (#16; leaning towards leaving visible-but-`:unavailable`
   products out of the first release), sales page with reviews/stats (#12),
   finishing the vendor onboarding flow (#46).
4. **Admin support tools** — enough to quickly find, view, edit, restore,
   or soft-delete any user/artist/product/order/review (part of #1).
   Includes the restore-button no-op and the missing `/admin/reviews`.
   Full flag moderation is NOT in this step (see 7).
   *Added 2026-11-23:* order tools for admins (cancel an order, remove
   an item). `Orders.cancel_order/2` and `remove_order_item/3` already
   allow an admin's scope (until then: console, `docs/deploy.md` §6).
   To let admins do more, add `:admin` to that function's allowed roles
   in `orders.ex`, with a test.
   *Added 2026-12-02 (S-8 commit B):* suspend / remove / restore buttons
   for a user. `Accounts.suspend_user/1`, `soft_delete_user/1` and
   `restore_user/1` exist (console only until then: `Release`,
   `docs/deploy.md` §6); the page must pass the returned `tokens` to
   `UserAuth.disconnect_sessions/1`, as the console commands do.
   *Added 2026-12-04 (C-8 commit B):* deleting a review as an admin
   exists (`Reviews.soft_delete_*_review/2` with an admin's scope; it sets
   `removed_by_admin`, so the writer can't write it again). A restore
   button for reviews must clear `removed_by_admin` as well as set the
   status back to `:active`.
   *Added 2026-11-27:* an admin hard delete for a conversation together
   with its orders (cascade: order items, reviews and their flags,
   messages; through `HardDelete.delete_with_flags/2`). The dev-only ✕
   in the inbox refuses a conversation that has an order, on purpose.
   *Added 2026-11-27:* the admin artist form can't save a profile that
   is only half set up; to be fixed with the onboarding rework (#46,
   which has the details).
   *Added 2026-11-09 (image storage step 2a):* admins can't publish a
   product. The admin "new product" form publishes it straight away if
   it has a photo, but a product created without one stays `:draft`,
   and neither the admin edit form nor the admin list can publish it
   (or a restored, `:unavailable` one) afterwards. Needs a Publish
   action (`Products.publish_product/1`) in the admin product pages.
5. **Email + focused security check** — real outgoing mail (#2, #10);
   basic authorization checks (can a vendor touch another vendor's data,
   can a buyer see another buyer's orders, upload safety) — part of #21.
   The `return_to` links (noted 2026-10-26): *DONE* 2026-11-30 as
   audit S-12 (step 2 above).
   *Added 2026-11-14:* account security for every outside service
   (#36) — not urgent for the private preview, but done meticulously
   before testers and again before launch.
   *Added 2026-11-19:* **keep libvips and the libraries behind it up to
   date** (libjpeg, libwebp, libheif, libde265, libpng, libtiff). The
   server rebuilds every upload from its pixels, so nothing hidden in a
   file survives, but a specially crafted image could still attack the
   image decoder itself while our server reads it (real cases: the 2023
   WebP flaw CVE-2023-4863, used in attacks). These libraries come from
   Debian through the Dockerfile, so they only get security fixes when
   the Docker image is rebuilt and deployed. Decide: a regular rebuild
   (e.g. monthly, and soon after a libvips/libwebp/libheif advisory),
   perhaps automatic (GitHub Actions, with the precommit check), and
   how we hear about advisories (Debian security announcements).
   `Release.image_support()` prints the libvips version (8.16.1 on Fly,
   2026-11-19). The upload size limits (25 MB, 52 MP) also help: they
   keep a crafted file from using up memory.
   *Added 2026-11-19:* **a rate limit on photo uploads per account**
   (developer's decision). Today one artist account could upload photo
   after photo, all of them legitimate, and keep both limiter slots
   busy so other artists wait or get "site is busy". The per-photo
   limits (25 MB, 52 MP, refused from the header alone) and the
   limiter (2 at a time) protect memory, but not fairness. Needed: at
   most N photos per account per hour (N from real use: an artist
   setting up a store adds maybe 20–50 photos in an evening), counted
   on the server (the browser can be bypassed), with a plain message
   when it's reached ("You've added a lot of photos in a short time.
   Please wait a few minutes and try again."). Only logged-in artists
   and admins can upload, so this is per account, not per IP. Check
   whether other actions need the same (sending messages, flag
   reports, log-in attempts).
   *Added 2026-11-27 (developer's request, important):* **set up
   logging properly, for an admin who isn't a server specialist.** The
   developer will run the site alone for a while. Today the app logs
   with Elixir's `Logger` to standard output only: on Fly that's
   `fly logs`, which shows only a recent stretch, can't really be
   searched, and nobody is told when an error happens. Needed, before
   testers:
   - **Easy to find:** one bookmarked web page for the logs, plus a
     short "how to look at the logs" section in `docs/deploy.md`.
   - **Kept long enough** to look back at a problem a tester reports
     days later (at least 30 days; decide the number, also for
     privacy: how long we keep anything about users).
   - **Searchable** by level and by ids (user, artist, order,
     product), so "what happened to order 123" is one search. That
     means attaching ids as `Logger` metadata (e.g.
     `Logger.metadata(order_id: ...)`), not only writing them into
     the message text.
   - **Aggregated:** e.g. errors per day, the most frequent errors,
     failed emails, failed photo uploads, at a glance.
   - **Alerts:** an email (or phone notification) when a new kind of
     error appears or errors pile up, so problems don't wait until
     someone looks.
   - **Informative:** go through what the app logs. Important events
     (registrations, orders and their status changes, failed mail,
     photo problems, refused actions such as `:unauthorized`) should
     each leave one clear line; noise should go.
   - **Never in logs:** passwords, log-in links and tokens, full email
     texts. Avoid email addresses and other personal details; ids are
     enough. Check where the logging service stores the data (country)
     and say so in the privacy policy.
   Options to weigh, with cost: Fly's own log search (the Grafana page
   in the Fly dashboard; check how long it keeps lines), shipping the
   logs to a hosted log service, and a separate error tracker made for
   Elixir that groups crashes and sends alerts. Ideally one simple
   setup, not three tools. Fits with real outgoing mail (above),
   since the alerts need mail too.
   *Added 2026-12-09 (developer's request):* **warnings must reach the
   admin loud and clear**, not only errors. Some problems are logged
   as warnings and the site keeps running, so nobody would notice:
   e.g. at startup, "libvips has no reader for [:heif]" (iPhone
   photos then refused for everyone; S-11 follow-up, step 2 item 8.4),
   "this server's libvips can't decode HEIC", "a photo waited too
   long for a processing slot", an order change undone after a
   deadlock (`grep -rn Logger.warning lib` lists them all). Decide
   which warnings alert (probably all `Logger.warning` and above, at
   first), how (email, phone notification), and how to keep it from
   becoming noise (one alert per kind, not per line). Perhaps also a
   banner on the admin pages for the most important ones.
   *Added 2026-12-09:* **a health check for Fly** (developer's request,
   not urgent). `fly.toml` has none, and with one Machine `fly deploy`
   replaces the running version in place: a new version that starts
   but then fails (crashes after start, can't reach the database)
   takes the site down until the previous image is deployed again
   (`docs/deploy.md` §6, "Rolling back"). The image check in the
   `release_command` (step 2 item 8.4) only covers photo support.
   Needed: an `[[http_service.checks]]` entry (and a cheap page or
   plug for it to call, e.g. `/health`, answering without the site
   password), and a deploy strategy where the old version keeps
   running until the new one passes (check what Fly offers for a
   single Machine, e.g. `strategy = "bluegreen"`, and what it costs).
   Check how it fits with `auto_stop_machines` (a sleeping Machine).
6. **Developer's own rehearsal** on the deployed site, as vendor, buyer,
   and admin; fix what turns up. Then **invite testers**.
   *Added 2026-12-03 (after S-10):* before testers, check what is
   inside the deployed image again (`docs/private/` deployment plan,
   step A.6; first checked 2026-12-03, all fine) and clean up the
   dev-only leftovers still there:
   - the five loose category pictures (`priv/static/images/cat-*.jpg`,
     `pottery-cat.jpg`) that `.dockerignore` lets through only because
     the sample categories point at them. When the categories and
     their pictures are redone, put the new pictures under
     `images/seed/` (or `site/`) and delete those five `!` lines in
     `.dockerignore`. Every other picture the site or the sample data
     needs is already under `images/seed/` or `images/site/` (the
     seed artists' work pictures moved to `images/seed/old/` with
     S-10; a test checks the sample data);
   - the unused `PageController` (no routes) with its templates
     `page_html/first.html.heex` (points at loose `artist-hero.jpg` /
     `pottery-cat.jpg`) and `home.html.heex` (Phoenix's own welcome
     page), and the loose images git
     still tracks in `priv/static/images/` (no longer shipped, but
     clutter);
   - anything else new in `priv/` that shouldn't ship (`.dockerignore`
     has to be updated by hand; git ignoring a file isn't enough).
7. **Before public launch** — full flag moderation pass (rest of #1),
   payments (#3, #4), anonymization (#9), thorough security audit incl. an
   experienced human reviewer (#21). Also remove the dev-only "hard
   delete a conversation" tool completely, from dev and test too, once
   testing no longer needs it (decided 2026-11-27): the ✕ button and
   its handler in `conversation_live/index.ex`,
   `Conversations.hard_delete_conversation_dev`, and their tests. It
   isn't in the deployed build, but a tool that deletes data shouldn't
   stay in the code longer than it's useful.

Test audit (#19) runs alongside, not as one block: in each pass, walk
through that area's tests (what they check, what's missing). A session
on how the test suite is organized is a good first step.
