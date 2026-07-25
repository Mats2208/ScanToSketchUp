# Licensing

This repository is **not** under a single license. Three parts, three licenses,
each chosen for what that part is meant to do.

| Path | License | File |
|---|---|---|
| Everything not listed below — `ios-scanner/`, `sketchup-extension/`, `scripts/`, `qa/`, `tests/`, `marketing-assets/`, docs | **Apache License 2.0** | [`LICENSE`](LICENSE) |
| `shared/` — the `.scanpkg` schemas, spec and fixtures | **CC0 1.0** (public domain) | [`shared/LICENSE`](shared/LICENSE) |
| `backend/` — Supabase Edge Function, migrations, mock server | **AGPL-3.0-or-later** | [`backend/LICENSE`](backend/LICENSE) |

## Why three

**The clients are Apache-2.0.** Use them, fork them, ship them commercially, put
them in a closed product — that's the point. Apache rather than MIT because it
grants patent rights explicitly and asks that forks not trade on this project's
name.

**The contract is public domain.** `shared/` defines the `.scanpkg` format: JSON
Schemas, the normative spec, and real fixtures. A file format is only worth
something if people implement it. CC0 removes every reason to hesitate — write a
reader for Blender, Revit, AutoCAD or anything else, and owe nobody anything, not
even attribution.

**The backend is AGPL-3.0.** If you deploy `backend/` as a network service, the
AGPL requires you to publish your modifications to it. Self-hosting for yourself,
your studio or your company is completely unaffected in practice — you are free
to run it, modify it and never publish anything, as long as you don't offer it as
a service to others.

The copyright holder is not bound by the AGPL when licensing his own work, and
may offer the backend under different terms.

## Practical guide

| What you want to do | Which license applies |
|---|---|
| Build the iOS app and ship it on the App Store | Apache-2.0 — go ahead |
| Ship the SketchUp extension, modified or not | Apache-2.0 — go ahead |
| Write a `.scanpkg` reader for another 3D tool | CC0 — no obligations at all |
| Run the backend for yourself or your company | AGPL — no obligation to publish unless you offer it as a service to third parties |
| Offer the backend as a hosted service to others | AGPL — you must publish your modifications to `backend/` |

## Contributing

Contributions are accepted under the license of the directory they touch
(Apache-2.0 for a PR to `ios-scanner/`, AGPL-3.0 for one to `backend/`). See
[`CONTRIBUTING.md`](CONTRIBUTING.md).

## Third-party material

Bundled fonts and generated imagery are listed in
[`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md). The application code has no
third-party software dependencies.
