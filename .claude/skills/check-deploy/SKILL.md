---
name: check-deploy
description: Read-only checks of the live site on Fly right after a `fly deploy` (addresses and redirects, the Machine's state and version, the deploy's photo check and start-up in the log, certificates), then a short list of what the developer still checks in the browser. Use when she says she has deployed, or types /check-deploy.
---

# Checking the live site after a deploy

The developer deploys from her own terminal (`docs/deploy.md` §6).
This skill only **looks**: never run `fly deploy`, `fly secrets set`,
`fly certs add/remove`, `fly machine ...` or anything else that
changes Fly. If a check fails, report it and suggest the next step; she
decides.

The site password and accounts are never typed or asked for in chat,
so these checks stop at the password box. What's behind it, she checks
in the browser (step 6).

## 1. Where to look

Read `fly.toml` in the repo root: `app` is the Fly app, and `PHX_HOST`
under `[env]` is the site's address (`localpalette.ca` since
2026-12-18, `docs/deploy.md` §4.7).

## 2. Addresses and redirects

```
curl -s -o /dev/null --max-time 20 -w "%{http_code}  -> %{redirect_url}\n" <url>
```

| URL | Expected |
|---|---|
| `https://<PHX_HOST>/` | `401` (the site password asks: the app is up) |
| `https://www.<PHX_HOST>/artists` | `301 -> https://<PHX_HOST>/artists` |
| `https://<app>.fly.dev/users/log-in` | `301 -> https://<PHX_HOST>/users/log-in` |
| `http://<PHX_HOST>/` | `301 -> https://<PHX_HOST>/` |

`000` means no answer: the Machine may still be waking up (it sleeps
when idle), so try once more after ~20 seconds before reporting it.
A `502`/`503` that stays: look at the log (step 4).

## 3. The Machine

- `fly status`: the `app` Machine is `started`.
- `fly releases | head -5`: the newest release is the one just
  deployed (minutes old), and its VERSION matches the Machine's in
  `fly status`.

## 4. The log

`fly logs --no-tail` prints only the **last 100 lines**, so run it
soon after the deploy. Look for:

- the release command's photo check (`docs/deploy.md` §4.5):
  `Photo readers open: [...] all others blocked: OK` and
  `HEIC decode: OK`. "Image check FAILED" means the deploy stopped and
  the old version still runs.
- `Running ArtsyNeighborWeb.Endpoint with Bandit ... at :::8080`: the
  app started.
- Real errors: `[error]` lines from the app, crash reports,
  `** (RuntimeError)` at start-up (e.g. a missing secret or `PHX_HOST`).

Harmless, always there (Fly's machinery, not our app): `ESOCK WARNING`,
`Failed open sctp dynamic library: libsctp.so.1`, `Reaped child
process ... SIGUSR1`, `can't run hallpass`, `could not enable checksum
offload`, `Main child exited normally with code: 0` (the release
command finishing). A `proxy ... [error]` line timed *before* the
deploy is usually the old Machine going to sleep during a request.
Give the time of any error so it's clear whether it's from before or
after the deploy.

If the photo-check lines aren't in the last 100 lines, say so (they
may have scrolled out); don't call it a failure.

## 5. Certificates

`fly certs list`: `<PHX_HOST>` and `www.<PHX_HOST>` both `Issued`.
(Fly renews them by itself; this catches a domain or DNS problem.)

The photos' address `photos.<PHX_HOST>` has its certificate from Tigris,
not Fly (`docs/tigris.md` §3.6), so check it directly:

```
curl -sv -o /dev/null https://photos.<PHX_HOST>/ 2>&1 | grep -E "subject:|verify|HTTP/"
```

Expected: `subject: CN=photos.<PHX_HOST>`, `SSL certificate verify ok`,
and `403 Forbidden` (Tigris doesn't list the bucket; that's fine).

## 6. Report

A short table: check, result, ✓ or ✗. Then explain any ✗ in plain
words with the next step (`fly logs` for more, `docs/deploy.md` §6
"Rolling back", or a fix to make). Then the list for her, in the
browser on the laptop and the phone:

1. `https://<PHX_HOST>`: padlock, the password box, the home page.
2. Log in.
3. The page(s) the deploy changed, and something that saves (a form),
   which checks that live pages work.
4. Anything specific to this change (say what).

Ask her to tell you what she sees, or to paste `fly logs --no-tail`
if something looks wrong.
