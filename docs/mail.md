# Mail for localpalette.ca

The runbook for the site's mail: what was set up, where, the DNS
records it needed, how it was checked, and what is still to do. A
companion to `docs/deploy.md` (the app and database) and
`docs/tigris.md` (photos).

**Status:** part 1 (Google Workspace, the mailbox people read) set up
and checked 2026-12-17. Part 2 (Postmark, the mail the site sends) not
started.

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

The site (Fly app) ──web API──▶ Postmark ──▶ the person's inbox      (part 2, not yet)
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
| Users | `admin@localpalette.ca` (the first user, so the Workspace admin), `anna@localpalette.ca` | each paid user costs; 2-Step Verification on for both |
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

## 3. Part 2: Postmark (not started)

To come: the account, the sender domain's DNS records (DKIM and a
Return-Path CNAME), the Swoosh Postmark adapter in
`config/runtime.exs`, the API token as a Fly secret, then the checks
of #10 in `NOTES.md` (registration, log-in links, email change,
review requests, with real inboxes).

## 4. Still to do in part 1

- **`hello@localpalette.ca`** as a free alias (Admin console →
  Directory → Users → the user → *Add alternate emails*), the
  address testers write to; then in Gmail *Send mail as* so replies
  can come from `hello@`.
- **`admin@`: a second paid user or an alias of `anna@`?** To decide
  (a separate admin login is a safety choice some people make; an
  alias is free).
- **DMARC reports** go to GoDaddy's address today. Change `rua=` to
  one of ours (or Postmark's free weekly DMARC digest) once Postmark
  is set up.
- The Gmail signature still has the template's "Mission Statement"
  line. Its link to `https://localpalette.ca` leads to the site
  (since 2026-12-18), which asks for the site password until launch.
