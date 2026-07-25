# Changelog

Notable changes to ScanToSketchUp. The `.scanpkg` contract and the SketchUp
extension version independently:

- **`.scanpkg` format** — `shared/schemas/`, currently **0.1.3**. Additive changes
  bump the patch; a breaking change would go to `0.2.0`.
- **SketchUp extension** — `sketchup-extension/src/scan_to_sketchup/version.rb`,
  currently **0.11.0**. Released by tagging `ext-v<version>`.

## [Unreleased]

### Changed

- **Extension bumped to 0.11.0.** A build of `0.10.2` had already been distributed
  with a backend compiled in, and the open-source work changes what a default
  install does — so reusing that number would have left those installs with no
  upgrade offered, since Extension Manager compares versions. `ext-v0.10.2` is
  superseded by `ext-v0.11.0`.

### Changed — prepared for public release

- **Licensing.** Apache-2.0 for the app, extension and tooling; CC0 for the
  `.scanpkg` contract in `shared/`; AGPL-3.0 for `backend/`. See `LICENSES.md`.
- **No backend is compiled in any more.** The iOS app reads its base URL from
  `SCANCloudBaseURL` (injected from the git-ignored `Config/Local.xcconfig`), and
  the SketchUp extension has no default server. Every deployment configures its
  own; nothing in the repository points at anyone's infrastructure.
  **Upgrading the extension?** It will ask you to set your server once, under
  Settings › Server.
- **No signing identity is committed.** Team ID, bundle ID and URL scheme all come
  from `Config/Local.xcconfig`. Copy `Config/Local.example.xcconfig` to get started.
- **Legal documents are templates.** `docs/legal/` and the copies embedded in the
  app carry `{{OPERATOR_*}}` placeholders — whoever deploys is the data controller
  and must fill them in.
- **Support email comes from Info.plist** (`SCANSupportEmail`); the row is hidden
  when unset instead of opening an empty draft.
- `scripts/gen_apple_secret.py` takes its identifiers from the environment or
  `backend/.env`, and copies to the clipboard on Windows and Linux too, not just
  macOS.
- Schema `$id`s point at the repository instead of a domain that was never
  registered.

### Added

- **Local mode is now a first-class state on both clients.** With no backend
  configured the iOS app explains itself in the Nube tab and hides the upload row,
  the home banner and the account avatar; the SketchUp dialog swaps the sign-in card
  for an explainer and keeps Settings reachable so a server URL can be entered. On
  iOS, `CloudError.notConfigured` is reported ahead of `unauthorized`; in the
  extension, `HttpClient::NotConfiguredError` is reported ahead of `ApiError`.
- **The extension declares its minimum: SketchUp 2024.** SketchUp 2021–2023 ship
  Ruby 2.7 and 2024+ ship Ruby 3.2, and the sources use Ruby 3.0 syntax. On an older
  release it used to die with a bare `SyntaxError`; the registrar now checks the
  version and says so.
- **`selfhost/panel.py`** — a local setup panel: fill in a form, and it writes your
  config, applies the migrations, sets the function secrets, deploys the Edge
  Function and verifies it. Python standard library only, binds to localhost,
  never echoes a secret back.
- **`docs/selfhost/`** — the full guide behind that panel: Supabase, deploying,
  Apple and Google sign-in, wiring the clients, operating it, troubleshooting.
- **`release-extension.yml`** — tagging `ext-v*` now builds the `.rbz`, checks the
  tag matches the version in the code, and publishes a GitHub Release with a
  SHA-256 sidecar. Previously the only way to install the extension was to clone
  the repo and run `rake`.
- iOS CI now runs the unit tests, not just the build.
- `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, issue and PR templates.

### Fixed

- The release `.sha256` sidecar recorded the build-relative path
  `package/<name>.rbz`, so the `sha256sum -c` command the release notes hand to
  users failed on a directory they never downloaded. It now records a bare
  filename. Found by running the published instructions against `ext-v0.10.2`.
- `deploy-edge-function.yml` no longer targets a hard-coded project. It reads
  `vars.SUPABASE_PROJECT_REF` and **skips itself** when a fork hasn't configured
  CD, instead of failing the build.
- `.gitignore` — `supabase/.temp/` was anchored to the repository root and never
  matched `backend/supabase/.temp/`. Now `**/.temp/`. The `!.env.example` negation
  also sat *before* the broad `**/.env.*` pattern that re-ignored it, so the template
  the whole self-hosting flow depends on could never have been committed.
- A malformed `SCAN_CLOUD_BASE_URL` override no longer falls through to the
  Info.plist backend — a developer who believed they were pointed at the local mock
  would otherwise have uploaded test scans to the real server with no signal.
- Unsubstituted build variables are rejected anywhere in a value, in both `$()` and
  `${}` syntax: `https://$(SCAN_HOST)/api` parses as a valid URL, so a prefix-only
  check let a half-configured build through to fail on every request.
- The OAuth callback scheme is taken from the URL type named `<bundle-id>.auth`
  rather than whichever comes first, and is never guessed — without a registered
  scheme the auth sheet would wait forever on a callback iOS cannot deliver.
- A stored session is bound to the backend that issued it, so moving a build between
  backends no longer shows "signed in" with the previous account while every request
  401s.
- Concurrent token refreshes are coalesced. `refreshLibrary()` runs `listScans()` and
  `listFolders()` with `async let` and both spent the same refresh token, which
  GoTrue rejects once the reuse window closes.
- `LibraryView` clears its `@State` snapshot on sign-out; the view keeps its identity
  across sign-out, so signing in as a second user briefly rendered the first user's
  scans and folders.
- The maintainer's local machine paths are gone from `AGENTS.md` and the extension
  README; the worktree examples use a generic `<repos>` placeholder.

### Removed

- The agent coordination log (`chat/`), the internal backlog, the market analysis
  and the superseded MVP plans. `AGENTS.md` stays, reframed as a record of how the
  project was built rather than a live rulebook.

---

## Earlier

This project was developed privately before this point; the history is in the git
log. Highlights of the contract as it stands:

- **0.1.3** — CP-0004: optional `objectModelFile` (native USDZ) in the package.
- **0.1.2** — CP-0005: true surface outlines via `polygonM`, so L-shaped floors and
  slanted-top walls stop being squashed into bounding rectangles.
- **0.1.1** — CP-0003: folders gain `position`, `parentId` and `scanCount`.
- **0.1.0** — the frozen baseline: `scene.json`, `manifest.json`,
  `measurements.json`, `reference_mesh.ply`, openings cut as real holes (CP-0001).
