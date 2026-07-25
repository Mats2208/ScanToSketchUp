# Self-hosting

ScanToSketchUp has **no shared backend**. If you want the cloud features — accounts,
uploading scans, folders, syncing to the designer — you run your own. It takes about
ten minutes and the free Supabase tier is enough to try it.

**You may not need any of this.** The app scans, measures and exports a `.scanpkg`
with no account and no server; you can move files with AirDrop, Files, or a USB
cable. The cloud is a convenience, not a requirement.

## The easy way

```bash
python selfhost/panel.py
```

A local page opens in your browser. Fill in the form, press Save, press Run
deployment. It writes your config, applies the migrations, sets the function
secrets, deploys the Edge Function, and verifies the result — showing you the live
output of every command.

Requirements: Python 3.8+ (already needed by this repo's tooling) and the
[Supabase CLI](https://supabase.com/docs/guides/cli). Nothing to install with pip,
no build step.

The panel binds to `127.0.0.1` only and requires a token minted at startup, so no
other page or machine can drive it. Secrets are written to `backend/.env` — which
git ignores — and are never displayed back in the browser or in the log pane.

## The manual way

Every step the panel runs is documented, in order, in
[`docs/selfhost/`](../docs/selfhost/). Read that if you prefer doing it by hand,
if you are deploying from CI, or if something in the panel failed and you want to
see what it was trying to do.

## What you end up with

| Piece | What it is |
|---|---|
| 6 migrations | Tables for scans, folders and components, plus the RLS policies and the storage bucket |
| 1 Edge Function (`api`) | The whole `/v1` API — auth, upload, list, download, folders |
| Your base URL | `https://<your-ref>.supabase.co/functions/v1/api` |

Paste that base URL into the SketchUp extension (Extensions › ScanToSketchUp ›
Settings › Server). For iOS, the panel already wrote it to `Config/Local.xcconfig`;
run `xcodegen generate` to pick it up.

## Before you let other people in

**Read the RLS policies** in `backend/supabase/migrations/`. Row Level Security is
the only thing separating one user's scans from another's — not the API, not the
anon key. If you get RLS wrong, everyone can read everything.

You are the data controller for your users. Fill in the operator fields in
`docs/legal/` before distributing the app, and see [`SECURITY.md`](../SECURITY.md)
for the rest.

## Developing without any of this

The repo ships a mock backend in Ruby that implements the same `/v1` contract:

```bash
cd sketchup-extension && rake mock:serve      # demo@scan.local / demo1234
```

Point the extension at `http://127.0.0.1:8787` and you can develop and test the
entire cloud path with no Supabase account and no network.
