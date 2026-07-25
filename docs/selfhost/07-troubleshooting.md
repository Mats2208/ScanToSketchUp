# 07 · Troubleshooting

Failures we've actually hit, and what each one meant.

## The panel

**`This doesn't look like the repo root`** — run it as `python selfhost/panel.py`
from the repository root, not from inside `selfhost/`.

**`Supabase CLI not found on PATH`** — install it
([docs](https://supabase.com/docs/guides/cli)) and restart the panel; PATH is read
at startup. On Windows, reopen the terminal after installing.

**Browser doesn't open** — the URL is printed in the terminal; open it manually. If
port 8910 is busy the panel picks the next free one, so use the printed URL rather
than a bookmarked one.

**`bad token`** — you have an old tab open from a previous run. Each run mints a new
token; reload from the printed URL.

**A secret field looks empty even though I saved it** — that's intentional. Secrets
are never sent back to the browser; the pill next to the label says `stored`.
Leaving a secret field blank on save keeps the stored value.

## Deployment

**`supabase link` asks for a database password I don't have** — it's the one set when
the project was created. Reset it in Project Settings › Database › Database password.

**`db push` says a relation already exists** — a migration was partly applied, or
something was created by hand in the dashboard. Compare
`supabase migration list` against `backend/supabase/migrations/`.

**`functions deploy` succeeds but every request 404s** — check the path. The function
is mounted at `/functions/v1/api` and the contract routes append to that, so a real
URL looks like `.../functions/v1/api/v1/scans` — yes, `v1` twice. That's not a typo.

**Every request 401s** — the function reads its config from **function secrets**, not
your shell. Run `supabase secrets list` and confirm `SUPABASE_SERVICE_ROLE_KEY` and
`SUPABASE_ANON_KEY` are set, then redeploy.

**Deployed fine, works from curl, fails from the app** — you probably changed the URL
in `Config/Local.xcconfig` without running `xcodegen generate`, so the old value is
still baked into `Info.plist`.

## Auth

**Apple login works on the phone, fails on the desktop extension** — the two flows
are configured separately, and the web one needs the Services ID plus the JWT client
secret. See [03-apple-signin.md](03-apple-signin.md).

**Apple web login stopped working after months of being fine** — the client secret
JWT expired. Apple caps it at 6 months and nothing warns you. Regenerate it.

**`invalid_client` from Apple** — the Services ID, the Team ID or the Key ID in the
JWT doesn't match what Apple has, or you configured the Services ID and never
pressed the final **Save**.

**`redirect_uri_mismatch` from Google** — the authorised redirect URI must be exactly
`https://<your-ref>.supabase.co/auth/v1/callback`. No trailing slash, right ref.

**Same email, two accounts** — GoTrue treats each provider as a separate identity by
default. Enable identity linking in Supabase, or use one provider everywhere.

**Login says success, then immediately signed out (extension)** — a solved bug worth
knowing about: `Sketchup.write_default` does not reliably round-trip a ~2 KB JSON
string containing quotes, so the session came back corrupt. The session is now stored
in a file under the cache dir instead. If you see this on a fork, check you haven't
reverted `Settings.session_write`.

## Scans and imports

**Upload succeeds, the extension doesn't see it** — polling is off by default.
Settings › refresh, or enable polling.

**A `.scanpkg` is rejected as invalid** — validate it directly, which tells you which
member and which schema rule failed:

```bash
python scripts/validate_scanpkg.py path/to/file.scanpkg
```

**Imports at the wrong scale** — the format is metres, always. If geometry arrives at
1/12 or 1/39.37 scale, something is applying an inch conversion twice. The extension's
unit handling is unit-tested; `rake test` should catch a regression.

**Furniture imports lying on its side** — solved in `upright_frame`: in real captures
the object's local Y is "up". If you're touching that code, the fixtures under
`shared/examples/` include cases that cover it.

## Storage

**Uploads fail with a size error** — check the bucket's file size limit in the
dashboard against your largest `.scanpkg`. A scan with a USDZ model attached
(CP-0004) can reach tens of megabytes.

**Storage full on the free tier** — see the sizing table in
[06-operating.md](06-operating.md). The reference mesh and the USDZ dominate.

## Still stuck?

Open an issue with the bug report template. Include the failing command, the
relevant `supabase functions logs api` output, and the `formatVersion` from your
`manifest.json`.

**Please redact your project ref, keys and tokens** — and never attach a scan of a
real place; use a fixture from `shared/examples/`.
