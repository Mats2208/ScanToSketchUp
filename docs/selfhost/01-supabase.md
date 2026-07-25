# 01 · Supabase project

## Create it

1. Sign in at [supabase.com](https://supabase.com) and create a new project.
2. Pick a region close to your users — every upload and download crosses it.
3. Save the database password somewhere safe. You'll need it for `supabase db push`
   and Supabase will not show it again.

The free tier gives you 500 MB of database and 1 GB of storage. A `.scanpkg` of a
single room is typically 200 KB – 3 MB depending on whether the reference mesh and
the USDZ model are included, so that's on the order of several hundred scans.

## Where each value lives

| Value | Where in the dashboard | Secret? |
|---|---|---|
| **Project ref** | Project Settings › General › Reference ID | No — it's in every request URL |
| **Project URL** | Project Settings › API › Project URL | No |
| **anon key** | Project Settings › API › Project API keys › `anon` | No, *if your RLS is correct* |
| **service_role key** | Project Settings › API › Project API keys › `service_role` | **Yes. Absolutely.** |
| **Access token** | Account (top-right) › Access Tokens | **Yes** — it can administer every project you own |

### About the anon key

It ships inside the app and the extension. That is normal and by design: it
identifies your project, it does not authorise anything by itself. What actually
protects your data is Row Level Security. An anon key against a table with no RLS
policy is a public database.

### About the service_role key

It **bypasses RLS completely**. Anyone holding it can read and modify every row of
every user. It belongs in exactly one place — the Edge Function's secrets — and
nowhere else. Never in the iOS app, never in the extension, never in a repository,
never in a log.

## What the migrations create

Six migrations in `backend/supabase/migrations/`, applied in order:

| Migration | What it adds |
|---|---|
| `0001_create_scans_and_storage` | The `scans` table, the storage bucket for `.scanpkg` files, and the base RLS policies |
| `0002_harden_set_updated_at` | Hardens the `updated_at` trigger function |
| `0003_create_components` | The `components` table (the SketchUp component library index) |
| `0004_components_kind` | Adds `kind` to components |
| `0005_create_folders` | The `folders` table for grouping scans |
| `0006_folders_expand` | CP-0003: `position`, `parentId`, `scanCount` |

They are the complete definition of your database. Nothing was created by hand in
the dashboard — if you find something that only exists in a dashboard and not in a
migration, that's a bug and we want to hear about it, because it means a fresh
self-host would be broken.

## Auth settings worth checking

Authentication › Providers:

- **Email** — on by default. Decide whether you want email confirmation on; for a
  small crew it's usually more friction than value, for a public deployment it isn't.
- **Apple** — see [03-apple-signin.md](03-apple-signin.md).
- **Google** — see [04-google-signin.md](04-google-signin.md).

Authentication › URL Configuration: the callback used by the OAuth flows is
`https://<your-ref>.supabase.co/auth/v1/callback`. You'll register that same URL
with Apple and Google.

## Next

→ [02 · Deploying](02-deploy.md)
