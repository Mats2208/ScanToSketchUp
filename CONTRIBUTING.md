# Contributing to ScanToSketchUp

Thanks for looking. This project ships three deliverables wired by one frozen
contract, so read the part that matches what you want to work on.

**You do not need a Mac to contribute.** The SketchUp extension, the backend, the
`.scanpkg` contract and the Python tooling are all cross-platform. Only the iOS app
requires macOS and Xcode.

**Licensing:** contributions are accepted under the license of the directory they
touch — Apache-2.0 for most of the repo, AGPL-3.0 for `backend/`, CC0 for
`shared/`. See [`LICENSES.md`](LICENSES.md).

---

## The contract comes first

Everything the producer (iOS) and the consumer (SketchUp) agree on lives in
[`shared/`](shared): JSON Schemas, the normative spec, and real fixtures.

**Nobody edits the schemas directly.** If you hit a limit in the format, file a
**Change Proposal**:

1. Read [`shared/docs/CONTRACT_CHANGE_PROPOSALS.md`](shared/docs/CONTRACT_CHANGE_PROPOSALS.md).
2. Open an issue with the **Contract change (CP)** template, describing what you
   cannot express today.
3. A proposal ships only once both sides — producer and consumer — accept it, and
   the version bumps. Additive changes stay `0.1.x`; breaking changes go `0.2.0+`.

This is stricter than it looks arbitrary. It is the reason the two halves have
never desynced, and it matters practically: the `/v1` cloud API is client-agnostic
on purpose, so a breaking change is expensive for **every** deployment out there,
not just yours.

---

## Running things

### The contract — no Xcode, any OS

```bash
python scripts/generate_fixture.py
python scripts/validate_scanpkg.py shared/examples/sample-wall-corner.scanpkg
pytest tests/ -v
```

### SketchUp extension — unit tests run on any OS

The unit tests are pure Ruby and never load the SketchUp API:

```bash
cd sketchup-extension
rake test        # unit tests (hermetic)
rake build       # builds the .rbz into package/
```

Cloud integration tests spin up the mock server:

```bash
rake test:integration
```

You can develop the **entire extension against the mock backend**, with no
Supabase account and no network:

```bash
cd sketchup-extension && rake mock:serve   # seeded user: demo@scan.local / demo1234
```

### iOS app — macOS only

Requires Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The
`.xcodeproj` is generated and never committed.

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig   # then fill in your values
xcodegen generate
xcodebuild build -project ScanToSketchUp.xcodeproj -scheme ScanToSketchUp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
xcodebuild test  -project ScanToSketchUp.xcodeproj -scheme ScanToSketchUp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

Real LiDAR capture needs a physical iPhone or iPad Pro. The simulator covers UI,
geometry and the export flow.

### Backend

See [`docs/selfhost/`](docs/selfhost/). The cloud is **optional**: the app scans,
measures and exports `.scanpkg` with no account and no server.

---

## Ground rules

- **Stay in your zone.** A change to the iOS app should not touch
  `sketchup-extension/`, and vice versa. If your change needs both sides to move,
  it is a contract change — see above.
- **Tests travel with the change.** Geometry and parsing logic is pure and tested;
  keep it that way. A PR that changes geometry without a test will not be merged.
- **No new dependencies without discussion.** The iOS app has **zero**
  third-party dependencies (Apple frameworks only) and the extension bundles no
  gems. That is deliberate: it keeps licensing clean and builds reproducible.
  Adding one needs a justification in the PR.
- **No telemetry.** There is no analytics, crash reporting or tracking in this
  project, and there will not be.
- **Never commit deployment-specific values.** Project refs, team IDs, URLs and
  keys belong in local files git ignores (`Config/Local.xcconfig`, `backend/.env`).
  See [`SECURITY.md`](SECURITY.md).
- **Never commit a real scan.** A `.scanpkg` is a measurement of a real place. Use
  the fixtures in `shared/examples/`.

## Commits and PRs

- Prefixes: `feat(scope):`, `fix(scope):`, `docs(scope):`, `perf(scope):`.
- One logical change per PR. Small PRs get reviewed; 2000-line PRs sit.
- CI must be green: contract conformance, extension tests, iOS build.
- Describe *why*, not *what*. The diff already says what.

## Maintainer expectations

Maintained by one person alongside other work. Issues and PRs get read, but
reviews may take days. If something is urgent for you, say so — and if you need it
to move faster than this project can, forking is explicitly fine. That is what the
license is for.
