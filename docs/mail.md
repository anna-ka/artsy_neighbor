# Mail for localpalette.ca

The runbook for the site's mail: what was set up, where, the DNS
records it needed, how it was checked, and what is still to do. A
companion to `docs/deploy.md` (the app and database) and
`docs/tigris.md` (photos).

**Status:** part 1 (Google Workspace, the mailbox people read) set up
and checked 2026-12-17. Part 2 (Postmark, the mail the site sends) set up
and deployed 2026-12-18 (v27), checks 1–3 of §3.5 passed; Postmark
approved the account 2026-12-19, so it can now send to any address
(the checks of #10 are next).

Never put a password, API token or secret in this file. They live in
the services themselves, in Fly's secrets, and in the developer's
Passwords app, nowhere in the repo.

---

## 1. What runs where

Mail has two separate jobs, done by two services (decided 2026-12-17):

```
Testers, artists, buyers ──write to──▶ hello@ / anna@localpalette.ca
                                        Google Workspace (Gmail)
                                        the developer reads and answers here

The site (Fly app) ──web API──▶ Postmark ──▶ the person's inbox      (part 2)
  registration, log-in links,
  email change, review requests
```

- **Google Workspace** is the mailbox: Gmail with our own domain, for
  mail people read and answer.
- **Postmark** (part 2) sends the mail the site writes by itself
  ("transactional" mail). The site hands each message to Postmark over
  the web (`config/prod.exs` already uses `Swoosh.ApiClient.Req`).
  Why not send through Google: no record of what was delivered or
  bounced, Google's limits on automated sending, and SMTP sign-in from
  Fly's servers is awkward.

| Piece | Where | Notes |
|---|---|---|
| Domain `localpalette.ca` | GoDaddy | registered there; GoDaddy also runs its DNS (nameservers `ns43`/`ns44.domaincontrol.com`) |
| Mailbox | Google Workspace, Business Starter, monthly (Flexible) billing | signed up 2026-12-17; region Canada |
| Users | `admin@localpalette.ca` (the first user, so the Workspace admin), `anna@localpalette.ca`, `hello@localpalette.ca` (added 2026-12-18 as a user, not an alias; see §4) | each paid user costs; 2-Step Verification on for admin@ and anna@ |
| Admin console | https://admin.google.com, signed in as `admin@` | not in Gmail itself |

**Privacy note** (for the privacy page): Business Starter can't choose
where mail is stored, so it may be kept in the US.

## 2. Part 1: Google Workspace (done 2026-12-17)

### 2.1 Sign-up

1. At https://workspace.google.com, **Get started**. Business name
   LocalPalette, "Just you", region Canada, the developer's personal
   address as contact.
2. "Does your business have a domain?": **yes**, `localpalette.ca`.
3. The first username and a password (Passwords app, never in chat).
   The first user is the admin of the whole domain.
4. **Business Starter**, Flexible (monthly) billing. Skipped the offers
   of higher plans, add-ons and buying a domain.
5. Domain verification: Google offered **Sign in to GoDaddy** and set
   up the DNS records itself (GoDaddy's "Domain Connect", the
   `_domainconnect` record). Before clicking it we checked GoDaddy's
   DNS table: there were no MX records, so no mail was in use that
   the automatic setup could break. Don't use GoDaddy's own "Create
   MX records" or "Connect Domain" buttons for this.
6. 2-Step Verification turned on for each user (Google Account →
   Security).

### 2.2 The DNS records (GoDaddy, as of 2026-12-18)

GoDaddy → My Products → `localpalette.ca` → **DNS** → DNS Records.
DNS records are public, so sharing a screenshot of this table is safe.

| Type | Name | Value | What it is | Added by |
|---|---|---|---|---|
| A | `@` | `66.241.125.21` | where the bare domain points: our Fly app (IPv4, shared with other Fly apps) | us, 2026-12-18 (was GoDaddy's "WebsiteBuilder Site" page); `docs/deploy.md` §4.7 |
| AAAA | `@` | `2a09:8280:1::1e7:cf68:0` | the same, IPv6 (our app's own address) | us, 2026-12-18; `docs/deploy.md` §4.7 |
| NS (×2) | `@` | `ns43`/`ns44.domaincontrol.com` | GoDaddy runs the DNS | GoDaddy; never touch |
| SOA | `@` | primary nameserver | DNS housekeeping | GoDaddy; never touch |
| CNAME | `www` | `localpalette.ca` | `www.` goes where the bare domain goes | GoDaddy |
| CNAME | `photos` | `an-preview-g3ukxp-photos.t3.tigrisbucket.io` | the photos' address: our public Tigris bucket. Must stay: Tigris renews its certificate through it | us, 2026-12-18; `docs/tigris.md` §3.6 |
| CNAME | `_domainconnect` | `_domainconnect.gd.domaincontrol.com` | lets services like Google add records when you sign in to GoDaddy | GoDaddy |
| TXT | `_dmarc` | `v=DMARC1; p=quarantine; adkim=r; aspf=r; rua=mailto:dmarc_rua@onsecureserver.net;` | DMARC: mail claiming to be from us that fails the checks goes to spam; reports go to GoDaddy | GoDaddy; report address to change (§4) |
| MX | `@` | `smtp.google.com`, priority 1 | mail *to* `@localpalette.ca` goes to Google | Google |
| TXT | `@` | `google-site-verification=…` | proves to Google we own the domain; keep it | Google |
| TXT | `@` | `v=spf1 include:dc-bdaca08905._spfm.localpalette.ca ~all` | SPF: servers allowed to send as `@localpalette.ca` | Google via GoDaddy |
| TXT | `dc-bdaca08905._spfm` | `v=spf1 include:_spf.google.com ~all` | the second half of SPF (GoDaddy splits it in two) | Google via GoDaddy |
| TXT | `google._domainkey` | `v=DKIM1; k=rsa; p=…` (a long public key) | DKIM: the key receivers use to check Google's signature on our mail | Google |

Only one SPF record (`v=spf1 …`) may sit on `@`. Postmark (part 2)
doesn't need it changed: it uses its own records.

### 2.3 Switching DKIM on

The DNS record alone isn't enough: Google has to start signing too.
https://admin.google.com → **Apps → Google Workspace → Gmail →
Authenticate email** → domain `localpalette.ca`. Status said
*"Authenticating email with DKIM"* (Domain Connect had already
switched it on). If it says *"Not authenticating"*, click **Start
authentication**; it can take up to a day.

### 2.4 Checks (passed 2026-12-17)

1. Mail from a personal Gmail to `anna@localpalette.ca` arrives.
2. A reply from `anna@` to the personal Gmail arrives. There, open it →
   **⋮ → Show original**. The `Authentication-Results` line must say
   `spf=pass`, `dkim=pass header.i=@localpalette.ca` and
   `dmarc=pass`. All three passed.

## 3. Part 2: Postmark (set up 2026-12-18; approved 2026-12-19)

The site's own emails (log-in links, confirmations, email change,
review requests) go out through Postmark. The sender is
**`LocalPalette <hello@localpalette.ca>`** (her choice, 2026-12-18),
set in one place: `ArtsyNeighbor.Mailer.sender/0`. Replies go to
`hello@`, so **that address must exist in Google Workspace (§4)
before this code is deployed** (as a user or an alias): otherwise a
reply to a log-in or review email bounces.

### 3.1 The account and the server

1. Sign up at https://postmarkapp.com with `anna@localpalette.ca`,
   company LocalPalette. Password in the Passwords app.
2. A **Server** named `LocalPalette` (Postmark's word for one app's
   sending setup). It has message streams: we use the **Default
   Transactional Stream** (Swoosh sends there when none is named).
   Never send newsletters or announcements through it.
3. **New accounts are "pending approval":** until Postmark approves
   the account by hand, it only sends to addresses at our own domain
   (e.g. `anna@localpalette.ca`). Request approval from the account
   page, describing the site and that only transactional mail goes
   out. (Ours was approved 2026-12-19.)

### 3.2 The sender domain and its DNS records

Postmark → **Sender Signatures → Add Domain or Signature → Domain**,
`localpalette.ca`. Postmark shows two records to add at GoDaddy (DNS →
Add New Record). GoDaddy's **Name** field takes only the part before
`.localpalette.ca`.

| Type | Name (at GoDaddy) | Value | What it is |
|---|---|---|---|
| TXT | `20261218213250pm._domainkey` | `k=rsa;p=…` (a long public key) | DKIM: receivers check Postmark's signature on our mail with it |
| CNAME | `pm-bounces` | `pm.mtasv.net` | Return-Path: bounces go back to Postmark, and SPF is checked on Postmark's servers, not on our `@` SPF record |

Both added and **Verified** in Postmark 2026-12-18. Check from the terminal
(Google's public DNS over HTTPS; plain `dig` is blocked in Claude's
sandbox):

```bash
curl -s "https://dns.google/resolve?name=pm-bounces.localpalette.ca&type=CNAME"
curl -s "https://dns.google/resolve?name=20261218213250pm._domainkey.localpalette.ca&type=TXT"
```

### 3.3 The app

- `config/runtime.exs` (prod only): `Swoosh.Adapters.Postmark` with
  `api_key` from the **`POSTMARK_API_KEY`** environment variable.
  Required: without it the app refuses to start, with a message
  pointing here. Dev keeps the local mailbox (`/dev/mailbox`), tests
  the test adapter.
- `config/prod.exs` already sets `Swoosh.ApiClient.Req`, which the
  Postmark adapter uses to call Postmark's web API.

### 3.4 The token on Fly

Postmark → the server → **API Tokens** → copy the **Server API
token** (not the Account token). Then, in the terminal, with the token
still on the clipboard:

```bash
fly secrets set POSTMARK_API_KEY="$(pbpaste)"
```

`$(pbpaste)` puts in the clipboard's contents (type the command,
don't paste it, or the clipboard no longer holds the token; spaces or
a line break copied along are trimmed by `runtime.exs`), so the token never
shows on screen or in the shell's history. Setting the secret
restarts the Machines with the release already running, which doesn't
use it yet. That is harmless; **set the secret before deploying the
code**, or the new release won't start. Check it's there (names only,
never the values): `fly secrets list`.

### 3.5 Checks

Checks 1–3 passed 2026-12-18 (registration of `anna@localpalette.ca`
on v27: `spf=pass` via `pm-bounces.localpalette.ca`, `dkim=pass` with
`s=20261218213250pm`, `dmarc=pass`; the link in it logged in; Postmark
showed it delivered; the reply reached the `hello@` inbox). Never paste such an email with
its link into a chat or ticket: the link logs in.

1. Before approval: register on the site with `anna@localpalette.ca`
   (or log in with email); the email arrives, from LocalPalette
   `<hello@localpalette.ca>`. In Gmail **⋮ → Show original**: `spf=pass`,
   `dkim=pass header.i=@localpalette.ca`, `dmarc=pass`.
2. Postmark → the server → **Activity** shows the message as
   delivered.
3. Reply to that email: the reply reaches the `hello@` inbox.
4. If an email doesn't arrive: `fly logs --no-tail | grep Mailer`. A
   Postmark refusal shows its error code, e.g. `(422, Postmark error
   412)`: 412 means the account is still pending approval (only
   addresses at our own domain get mail), 406 that the address
   bounced before and Postmark blocks it, 10 a wrong token.
5. After approval, the checks of #10 in `NOTES.md` with Gmail `+`
   addresses: registration, log-in links, email change, review
   requests (complete an order).

### 3.6 Privacy note

Postmark is a US company: the emails (addresses and text) pass
through and are kept for a while in its systems (Activity keeps them
45 days by default). For the privacy page.

## 4. Still to do in part 1

- **`hello@localpalette.ca`** (the site's sender, the address testers
  write to) was made a separate paid user on 2026-12-18, not a free
  alias. It works; replies land in hello@'s own inbox. To decide,
  together with admin@ below: keep it (then turn on 2-Step
  Verification, and forward to anna@ or check it regularly), or delete
  the user and add `hello` as an alias of anna@ (Admin console →
  Directory → Users → anna@ → *Alternate email addresses*). Deleting a
  user deletes its mail, and the freed address may take a while
  before Google accepts it as an alias: do it at a quiet time. With
  an alias, Gmail's *Send mail as* lets anna@ reply from `hello@`.
- **`admin@`: a second paid user or an alias of `anna@`?** To decide
  (a separate admin login is a safety choice some people make; an
  alias is free).
- **DMARC reports** go to GoDaddy's address today. Change `rua=` to
  one of ours (or Postmark's free weekly DMARC digest) once Postmark
  is set up.
- The Gmail signature still has the template's "Mission Statement"
  line. Its link to `https://localpalette.ca` leads to the site
  (since 2026-12-18), which asks for the site password until launch.
