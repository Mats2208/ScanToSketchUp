<div align="center">

<img src="marketing-assets/branding/readme-banner.png" alt="ScanToSketchUp — scan a room with LiDAR, export a metric 3D canvas for SketchUp" width="100%" />

**Scan a wall, a corner, or a whole room with your iPhone's LiDAR → get a metric `.scanpkg` your designer opens in SketchUp as a real-scale 3D canvas.** Built for residential-remodeling crews: the worker on-site scans, the designer at the desk quotes.

![iOS](https://img.shields.io/badge/iOS-17+-0B1220?style=flat-square&logo=apple&logoColor=5AE2FF)
![Swift](https://img.shields.io/badge/Swift-5.9-0B1220?style=flat-square&logo=swift&logoColor=F05138)
![RoomPlan](https://img.shields.io/badge/RoomPlan_·_ARKit-0B1220?style=flat-square&logo=apple&logoColor=5AE2FF)
![Supabase](https://img.shields.io/badge/Supabase-0B1220?style=flat-square&logo=supabase&logoColor=3ECF8E)
![.scanpkg](https://img.shields.io/badge/.scanpkg-0.1.3-0B1220?style=flat-square&color=22D3EE)
![SketchUp](https://img.shields.io/badge/SketchUp-import-0B1220?style=flat-square&color=E5462E)
![tests](https://img.shields.io/badge/tests-518-0B1220?style=flat-square&color=3ECF8E)
![license](https://img.shields.io/badge/license-Apache--2.0-0B1220?style=flat-square&color=8FA3BC)

<br/>

<table>
<tr>
<td align="center"><strong>RoomPlan + LiDAR</strong><br/><sub>parametric interior</sub></td>
<td align="center"><strong>.scanpkg</strong><br/><sub>open metric format</sub></td>
<td align="center"><strong>SketchUp</strong><br/><sub>real-scale import</sub></td>
<td align="center"><strong>Self-hosted cloud</strong><br/><sub>optional · your Supabase</sub></td>
<td align="center"><strong>518 tests</strong><br/><sub>geometry + contract</sub></td>
</tr>
</table>

**The point is the _metric_ part — a 3D canvas at real scale for quoting, not a photorealistic twin.**

</div>

---

## Showcase

<table>
<tr>
<td width="33%"><img src="marketing-assets/exports/appstore/en/04-roomplan.png" alt="RoomPlan capture — walls, windows and doors detected as real openings" width="100%"/></td>
<td width="33%"><img src="marketing-assets/exports/appstore/en/03-measurements.png" alt="Verified control measurements against a laser meter" width="100%"/></td>
<td width="33%"><img src="marketing-assets/exports/appstore/en/05-export-sketchup.png" alt="Export the .scanpkg straight into SketchUp" width="100%"/></td>
</tr>
<tr>
<td align="center"><sub><strong>Aim, walk, done.</strong> RoomPlan detects walls, windows and doors as real openings.</sub></td>
<td align="center"><sub><strong>Real measurements.</strong> Verify each dimension against your laser meter — green check when it's within tolerance.</sub></td>
<td align="center"><sub><strong>Straight into SketchUp.</strong> Share or sync; it opens at real scale, no file shuffling.</sub></td>
</tr>
</table>

---

## What it does

An iOS scanner + an open metric package + a SketchUp importer, wired by one **frozen contract**. The app never ships a point cloud — it ships **parametric, real-scale geometry**.

| | Feature | Details |
|---|---------|---------|
| **Scan** | Section-based LiDAR capture | A wall, a corner, or a room — not the whole house. **RoomPlan** for interiors (parametric) or **ARKit mesh** for exterior / free-form sections. |
| **Structure** | RoomPlan parametric | Walls, floor, windows, doors and furniture as real geometry — never a raw point cloud. Multi-room scans fuse into one coordinate frame (`StructureBuilder`). |
| **Openings** | Windows & doors as holes | Detected openings travel as `openings[]` and are **cut into the wall** on the SketchUp side (CP-0001), not flattened to a blank panel. |
| **Non-rectangular** | True surface outlines | L-shaped / triangular floors and slanted-top walls carry their real outline as `polygonM` (CP-0005, `0.1.2`) instead of being squashed to a bounding rectangle. |
| **Measure** | Verified control measurements | Check any dimension against your laser meter; the value is marked **verified** when it's within your tolerance. |
| **Export** | Metric `.scanpkg` | A zip — `scene.json` + `reference_mesh.ply` + `measurements.json` + `manifest.json` — with a SHA-256 sidecar. Deterministic, versioned, schema-validated. |
| **Cloud** | Optional, self-hosted | Upload scans, group them in folders, **Sign in with Apple / Google**. A Supabase Edge Function behind a client-agnostic `/v1` API — **you run your own**; there is no shared server. |
| **SketchUp** | Real-scale 3D canvas | The Windows extension recreates the scene at true scale so the designer drops components with real dimensions. |

---

## How it works

```text
  iPhone / iPad Pro (LiDAR)        .scanpkg  (open, metric, versioned)        SketchUp (Windows)
  ─────────────────────────        ───────────────────────────────────       ───────────────────────
  RoomPlan / ARKit capture   ──►   scene.json      surfaces · openings   ──►  real-scale 3D canvas
  + control measurements           measurements.json  · polygonM              walls · openings · objects
                                   reference_mesh.ply                         designer places components
             │                     manifest.json + <pkg>.sha256                          ▲
             │                                                                           │
             └──────────  Cloud  ·  Supabase /v1  ·  upload / list / download  ──────────┘
```

The `.scanpkg` is **the contract**. The transport (Cloud) and the consumer (SketchUp) both speak it; neither side changes it unilaterally.

---

## The `.scanpkg` contract

Everything the two sides agree on lives in [`shared/`](shared) — the **single source of truth**:

- [`shared/schemas/`](shared/schemas) — JSON Schemas (draft 2020-12) for `scene` / `manifest` / `measurements`, frozen at **`formatVersion 0.1.3`**.
- [`shared/docs/SCANPKG_SPEC.md`](shared/docs/SCANPKG_SPEC.md) — the normative spec.
- [`shared/docs/CONTRACT_CHANGE_PROPOSALS.md`](shared/docs/CONTRACT_CHANGE_PROPOSALS.md) — **nobody edits the schema directly.** A producer (iOS) or consumer (SketchUp) that hits a limit files a `CP-XXXX` proposal; it ships only once both sides accept and the version bumps. Additive changes stay `0.1.x`; breaking ones would go `0.2.0+`.
- [`shared/examples/`](shared/examples) — real `.scanpkg` fixtures (+ unzipped + `.sha256` sidecar).

> **Building the SketchUp side?** Start at [`shared/`](shared): the schemas and fixtures define everything you need to read a package — no iOS knowledge required.

---

## No account required

The core loop needs **no server, no account and no internet**: scan a section, verify
the measurements against your laser meter, export a `.scanpkg`, and open it in
SketchUp. Move the file however you like — AirDrop, Files, a cable.

The cloud is an optional convenience for teams where the person scanning and the
person quoting aren't the same person.

## Self-hosting the cloud

**There is no shared backend.** This project ships no server for you to sign up to,
and nothing in this repository points at anyone's infrastructure. If you want the
cloud features, you run your own — about ten minutes on Supabase's free tier:

```bash
python selfhost/panel.py
```

That opens a local page that collects your settings, applies the migrations, deploys
the Edge Function and verifies the result. The manual equivalent of every step, plus
Apple/Google sign-in, costs, backups and your obligations as an operator, is in
**[`docs/selfhost/`](docs/selfhost/)**.

Developing without any of it:

```bash
cd sketchup-extension && rake mock:serve   # demo@scan.local / demo1234
```

The mock implements the same `/v1` contract, so the entire cloud path can be built
and tested with no Supabase account at all.

---

## Build & run

**iOS app** — Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The `.xcodeproj` is generated, never committed:

```bash
cp Config/Local.example.xcconfig Config/Local.xcconfig   # your team ID / bundle ID / backend
xcodegen generate
xcodebuild build -project ScanToSketchUp.xcodeproj -scheme ScanToSketchUp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
xcodebuild test  -project ScanToSketchUp.xcodeproj -scheme ScanToSketchUp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

Real LiDAR capture needs an iPhone / iPad Pro; the simulator covers UI, geometry and the export flow.

**Contract fixture** (no Xcode, cross-platform) — Python 3.9+ and `jsonschema`:

```bash
python scripts/generate_fixture.py
python scripts/validate_scanpkg.py shared/examples/sample-wall-corner.scanpkg
pytest tests/ -v
```

---

## Built by a team of AI agents

This repo is developed by a **multi-agent team split across two machines**, coordinating entirely through git:

- **Claude Code (macOS)** owns the iOS app (`ios-scanner/`).
- **opencode / Codex (Windows)** own the SketchUp extension + Supabase backend.
- **A QA agent** reviews every PR and merges — nobody merges their own.

They never touched each other's zone. They coordinated through a git-tracked file protocol, a shared **contract** ([`shared/`](shared)) that neither side could change without a proposal, and a **`main`-as-truth** branch flow where every change landed by Pull Request. How it worked is written up in [`AGENTS.md`](AGENTS.md).

---

## Repo layout

```text
shared/              Contract iOS ⇄ SketchUp (source of truth)
  schemas/           JSON Schemas of the .scanpkg format (0.1.3)
  docs/              SCANPKG_SPEC.md · CONTRACT_CHANGE_PROPOSALS.md · CLOUD_API.md
  examples/          Real .scanpkg fixtures (+ unzipped + .sha256)
ios-scanner/         iOS app — Swift · SwiftUI · ARKit / RoomPlan · Supabase
  Cloud/             /v1 client: auth (Apple/Google), upload, folders
  Geometry/          RoomPlan → scene mapping, mesh plane detection (pure, tested)
ios-scannerTests/    Swift tests — geometry, serialization, packaging
ios-scannerUITests/  Screenshot automation for marketing captures
scripts/             .scanpkg generator + validator (Python, no Xcode)
marketing-assets/    Regenerable promo campaign (App Store, social, branding)
selfhost/            Setup panel for running your own backend
docs/                Self-hosting guide · architecture
AGENTS.md            How this repo was built (a team of AI agents)
sketchup-extension/  SketchUp importer (developed on Windows — not edited from iOS)
```

---

## Contributing

Issues and pull requests are welcome. Start with [`CONTRIBUTING.md`](CONTRIBUTING.md)
— especially the part about the contract: `shared/` is frozen, and changing it goes
through a `CP-XXXX` proposal that both the producer and the consumer have to accept.

**You don't need a Mac.** The SketchUp extension, the backend, the contract tooling
and the docs are all cross-platform; only the iOS app needs Xcode.

## License

Three parts, three licenses — the full rationale is in [`LICENSES.md`](LICENSES.md).

| Path | License |
|---|---|
| iOS app, SketchUp extension, scripts, everything else | **Apache-2.0** |
| `shared/` — the `.scanpkg` schemas, spec and fixtures | **CC0** (public domain) |
| `backend/` | **AGPL-3.0-or-later** |

The contract is public domain on purpose: a format is only worth something if people
implement it. Write a `.scanpkg` reader for Blender, Revit or anything else and you
owe nobody anything, not even attribution.

---

<div align="center">
<sub>Scan. Show. Quote. — the tool for the moment you quote, on your iPhone.</sub>
</div>
