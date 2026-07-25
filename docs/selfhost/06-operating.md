# 06 · Operating it

Running a backend for other people is a different job from writing code. This page
is the part that's easy to skip and expensive to skip.

## RLS is your entire security model

The anon key ships inside every client. It is not a password. The only thing that
stops user A from reading user B's scans is **Row Level Security** on your tables.

Before letting anyone else in:

```bash
# read every policy you have
grep -rn "POLICY\|ENABLE ROW LEVEL SECURITY" backend/supabase/migrations/
```

Then verify it empirically rather than by reading — create two accounts, upload a
scan with each, and confirm that neither can list or download the other's:

```bash
cd qa
CONF_BASE_URL=https://<your-ref>.supabase.co/functions/v1/api rake conformance
```

The conformance suite in `qa/` is black-box: it drives the real `/v1` API the same
way a client would. Run it against your deployment, not just the mock.

## Costs and quotas

The free Supabase tier gives roughly 500 MB of database and 1 GB of storage, and
pauses projects after a week of inactivity (they resume on the next request, with a
cold start).

What actually consumes your quota is **storage**, and the driver is what's inside
each `.scanpkg`:

| Contents | Typical size |
|---|---|
| `scene.json` + `manifest.json` + `measurements.json` only | 20–200 KB |
| \+ `reference_mesh.ply` | 0.5–3 MB |
| \+ `object_model.usdz` (CP-0004) | 2–20 MB |

A crew doing a few scans a day will outgrow the free tier in months, not days. Watch
Reports › Storage in the dashboard, and decide on a retention policy before you're
forced into one.

## Backups

The free tier does **not** include point-in-time recovery. Two things are worth
scripting from day one:

```bash
# database
supabase db dump -f backup-$(date +%F).sql

# storage — no first-class CLI export; use the S3-compatible endpoint or the
# storage API. Whatever you choose, test the RESTORE, not just the backup.
```

An untested backup is a guess.

## You are the data controller

If other people use your deployment, you are legally responsible for their data —
not the maintainers of this project, who have no access to it and cannot help.

Practically:

- `docs/legal/privacy-policy.md` and `terms-of-service.md` are **templates**. Fill in
  the operator placeholders with your own name, contact and jurisdiction before
  distributing the app. Shipping them with the placeholders intact is worse than
  shipping nothing.
- Those same files are embedded in the app at `ios-scanner/Resources/Legal/` — update
  both, they're read at runtime.
- Account deletion must actually delete. `DELETE /v1/account` hard-deletes; if you
  publish on the App Store, guideline 5.1.1(v) requires it.
- A scan is a measurement of somebody's home or workplace. Treat the storage bucket
  with the seriousness you'd treat a photo library.

## Rotating credentials

| Credential | When | How |
|---|---|---|
| Apple client secret JWT | **Every 6 months, mandatory** | [03-apple-signin.md](03-apple-signin.md) step 3–4 |
| Supabase access token | If it might have leaked | Account › Access Tokens › revoke, then re-issue |
| service_role key | If it might have leaked | Project Settings › API › roll. **Everything using it must be redeployed** |
| Apple `.p8` | If lost or leaked | Revoke the key, create a new one, regenerate the JWT |

## Monitoring

```bash
supabase functions logs api --tail
```

There is **no telemetry in this project** — no analytics, no crash reporting,
nothing phoning home. That's a deliberate design decision, and it means your
function logs and the Supabase dashboard are your only visibility. If you need more,
add it in your own deployment; please don't send it upstream.

## Next

→ [07 · Troubleshooting](07-troubleshooting.md)
