# 02 · Deploying

The panel (`python selfhost/panel.py`) runs exactly these steps, in this order,
showing you the output. Here they are by hand.

All commands run from `backend/`.

## 0. Authenticate the CLI

```bash
export SUPABASE_ACCESS_TOKEN=...      # Account › Access Tokens
# or run `supabase login` for an interactive browser flow
```

## 1. Link the project

```bash
cd backend
supabase link --project-ref <your-project-ref>
```

This writes `backend/supabase/.temp/`, which git ignores. If it asks for the
database password, that's the one from when you created the project.

## 2. Apply the migrations

```bash
supabase db push
```

Creates the tables, the storage bucket and the RLS policies described in
[01-supabase.md](01-supabase.md). Safe to re-run — already-applied migrations are
skipped.

> **Stop and read the policies** in `backend/supabase/migrations/` before you let
> anyone else use this. RLS is the only thing isolating one user's scans from
> another's.

## 3. Set the Edge Function secrets

```bash
supabase secrets set \
  SUPABASE_SERVICE_ROLE_KEY=... \
  SUPABASE_ANON_KEY=... \
  APPLE_BUNDLE_ID=... \
  APPLE_SERVICE_ID=... \
  APPLE_CLIENT_SECRET=... \
  GOOGLE_CLIENT_ID=... \
  GOOGLE_CLIENT_SECRET=...
```

Only the first two are required. Skip any auth provider you're not using.

These are **function** secrets, not shell environment variables: they live in
Supabase and the function reads them with `Deno.env.get()`. Setting them locally in
your shell does nothing for the deployed function.

## 4. Deploy the function

```bash
supabase functions deploy api --no-verify-jwt
```

`--no-verify-jwt` is deliberate and **not** a security hole: the function validates
authentication itself, because some routes must be public — `/v1/auth/login`,
`/v1/auth/refresh` and `/v1/auth/apple` are how you get a token in the first place.
If Supabase rejected unauthenticated requests at the gateway, nobody could ever log
in.

## 5. Verify

```bash
curl -i https://<your-ref>.supabase.co/functions/v1/api/v1/health
```

Any answer other than a connection error means the function is deployed and
responding. A `401` or `404` still proves it's alive.

Then check the logs:

```bash
supabase functions logs api
```

## Continuous deployment (optional)

`.github/workflows/deploy-edge-function.yml` redeploys the function on every push to
`main` that touches `backend/supabase/functions/`. To enable it in your fork:

| Setting | Where | Value |
|---|---|---|
| `SUPABASE_PROJECT_REF` | Settings › Secrets and variables › Actions › **Variables** | your project ref |
| `SUPABASE_ACCESS_TOKEN` | Settings › Secrets and variables › Actions › **Secrets** | your access token |

Without both, the workflow **skips itself** rather than failing — so a fork that
doesn't care about CD sees a clean, green Actions tab.

## Next

→ [03 · Sign in with Apple](03-apple-signin.md) · [05 · Connecting the clients](05-clients.md)
