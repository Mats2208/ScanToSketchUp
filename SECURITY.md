# Security Policy

## Reporting a vulnerability

**Please do not open a public issue for security problems.**

Report privately through GitHub Security Advisories — the "Report a vulnerability"
button on the repository's Security tab. That channel stays private until a fix is
published.

Include what you found, how to reproduce it, and what an attacker could do with it.

Expect a first response within **7 days**. This project is maintained by one
person, so complex fixes may take longer; you will be kept informed either way.
Credit in the advisory unless you prefer otherwise.

## Scope

| Component | Risk profile |
|---|---|
| **iOS app** | On-device. Handles LiDAR captures, local files, and auth tokens in the Keychain |
| **SketchUp extension** | Runs inside SketchUp with full Ruby privileges and **parses untrusted `.scanpkg` files** — the zip and JSON parsing is the highest-risk surface in the project |
| **Backend** (`backend/`) | Supabase Edge Function + Postgres: auth, RLS policies, storage |

Especially worth reporting:

- A crafted `.scanpkg` that escapes the extraction directory (zip path traversal),
  writes arbitrary files, or achieves code execution inside SketchUp.
- Any way to read or modify another user's scans through the `/v1` API — an RLS
  bypass.
- Auth token leakage: tokens written to logs, stored unencrypted, or sent to an
  unintended host.
- Anything letting an unauthenticated caller consume a deployment's storage quota.

## Out of scope

- Vulnerabilities in Supabase, SketchUp, iOS or other upstream software — report
  those upstream.
- Findings that require a physically unlocked device or an already-compromised
  machine.
- A **self-hosted deployment misconfigured by its operator** (permissive RLS,
  leaked service role key, public bucket). If the misconfiguration is *easy to make
  because of our defaults or our documentation*, that is in scope and we want to
  know.

## For self-hosters

There is **no shared backend**. Every deployment is operated by whoever deployed
it, and the maintainers have no access to your instance or your users' data.

If you deploy this, you are the data controller for your users:

- Never commit `backend/.env`, `Config/Local.xcconfig`, or your service role key.
  Both are in `.gitignore`; keep it that way.
- The **service role key bypasses RLS entirely.** It belongs only in Edge Function
  secrets — never in the app, the extension, or any other client.
- Review the RLS policies in `backend/supabase/migrations/` before accepting real
  users. RLS is the only thing separating one user's scans from another's.
- Complete the operator fields in `docs/legal/` before distributing the app.
- Rotate the Apple client secret before it expires (Apple caps it at 6 months).

## Handling of scans

A `.scanpkg` contains the measured geometry of a real physical space, and may
include a reference mesh and a USDZ model. Treat one like a photograph of the
place it came from: don't attach real scans to public issues — use the fixtures in
`shared/examples/` instead.
