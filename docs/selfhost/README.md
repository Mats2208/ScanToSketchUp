# Self-hosting guide

Everything needed to run your own ScanToSketchUp backend, from an empty Supabase
account to a working cloud sync.

**Start here:** most people should just run `python selfhost/panel.py`, which does
all of this through a form. These pages are the reference behind it — read them if
you prefer doing it by hand, if you're deploying from CI, or if something failed
and you want to know what was being attempted.

## Do you even need a backend?

No. The core flow — scan a section, verify measurements, export a `.scanpkg`, open
it in SketchUp — works entirely offline with no account. The backend adds:

- accounts (email/password, Sign in with Apple, Sign in with Google)
- uploading scans from the phone and downloading them in SketchUp
- folders to organise scans
- the designer seeing new scans without anyone sending files around

If you don't need those, skip this guide entirely.

## Pages

| # | Page | What it covers |
|---|---|---|
| 01 | [Supabase project](01-supabase.md) | Creating the project, where each key lives, what the migrations create |
| 02 | [Deploying](02-deploy.md) | Link, migrations, secrets, Edge Function, verification. Manual equivalents of the panel |
| 03 | [Sign in with Apple](03-apple-signin.md) | App ID, Services ID, the `.p8` key, the 6-month client secret |
| 04 | [Sign in with Google](04-google-signin.md) | OAuth client and callback |
| 05 | [Connecting the clients](05-clients.md) | Pointing the iOS app and the SketchUp extension at your backend |
| 06 | [Operating it](06-operating.md) | RLS, costs, backups, your legal obligations as operator |
| 07 | [Troubleshooting](07-troubleshooting.md) | Every failure we've actually hit, and what it meant |

## What you need

- A [Supabase](https://supabase.com) account. Free tier is fine to start.
- The [Supabase CLI](https://supabase.com/docs/guides/cli).
- Python 3.8+ (already required by this repo's contract tooling).
- For Sign in with Apple only: a paid Apple Developer account ($99/yr). Not needed
  for email/password or Google.

## Architecture in one picture

```text
  iPhone (LiDAR)                Your Supabase project              SketchUp (desktop)
  ──────────────                ─────────────────────              ──────────────────
  scan + measure                Edge Function `api`                extension
        │                        ├── /v1/auth/*   ── Postgres           │
        └── upload .scanpkg ───► ├── /v1/scans/*  ── Storage ───────────┘ download
                                 └── /v1/folders/*
                                        │
                                   RLS policies
                              (the only thing isolating users)
```

The API is deliberately client-agnostic: it speaks the `/v1` contract documented in
[`shared/docs/CLOUD_API.md`](../../shared/docs/CLOUD_API.md), so anything that can
speak HTTP can be a client.
