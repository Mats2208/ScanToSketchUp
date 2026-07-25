# SketchUp extension

Reads a `.scanpkg` produced by the iOS scanner and rebuilds the scan as **native
SketchUp geometry** — walls, floor, openings cut as real holes, and furniture proxies
— at true metric scale, so a designer can drop components with real dimensions.

## Requirements

| | |
|---|---|
| **SketchUp** | **2024 or newer** |
| **Platform** | Windows and macOS |
| **Account** | None. Importing a local `.scanpkg` needs no server and no sign-in |

**SketchUp 2024 is a hard minimum, not a preference.** SketchUp 2021–2023 ship Ruby
2.7 and 2024+ ship Ruby 3.2; this extension's sources use Ruby 3.0 syntax. On an older
release it would fail with a bare `SyntaxError`, so the registrar checks the version
first and explains itself instead
([Ruby versions per release](https://ruby.sketchup.com/file.ReleaseNotes.html)).

> Verified: the pure-Ruby test suite (307 tests) runs on Ruby 3.3, and the `.rbz`
> builds. **Not yet verified inside the SketchUp application on either platform** —
> the project has been developed against SketchUp on Windows. If you run it on macOS,
> a report either way is welcome.

## Install

**From a release** — download the `.rbz` from the
[Releases page](https://github.com/Mats2208/ScanToSketchUp/releases), then in SketchUp:
**Extensions › Extension Manager › Install Extension…** and pick the file.

SketchUp will warn that the extension is not signed by Trimble. That is expected for
a build that did not go through the Extension Warehouse; install it anyway, or build
it yourself from source:

```bash
cd sketchup-extension
rake build          # writes package/scan_to_sketchup-<version>.rbz
```

## The cloud is optional

The extension ships with **no server configured**, because this project has no shared
backend — each team hosts its own. Importing a local `.scanpkg` works with no account
at all.

To use the cloud features, paste your backend's URL under
**Extensions › ScanToSketchUp › Configuración › Servidor**. Setting one up takes about
ten minutes: see [`../docs/selfhost/`](../docs/selfhost/).

For development there is a mock server that implements the same `/v1` contract, with
no Supabase account and no network:

```bash
rake mock:serve     # http://127.0.0.1:8787 — demo@scan.local / demo1234
```

## Development

```bash
rake test               # 307 pure-Ruby unit tests; never loads the SketchUp API
rake test:integration   # drives the full cloud path against the mock server
rake build              # packages the .rbz (pure-Ruby zip writer, no external tools)
```

The unit tests are deliberately SketchUp-free, so the parsers, validation, unit
conversion, vector maths and ZIP reader can be developed and tested on any machine
with a system Ruby — no SketchUp licence required. Only the geometry that actually
touches the SketchUp API needs the application.

## Starting point

Everything the extension needs in order to consume a package lives in
[`../shared`](../shared):

- **Format spec:** [`../shared/docs/SCANPKG_SPEC.md`](../shared/docs/SCANPKG_SPEC.md)
- **JSON Schemas:** [`../shared/schemas`](../shared/schemas) — validate `manifest.json`, `scene.json`, `measurements.json`
- **Fixtures:** [`../shared/examples/`](../shared/examples) — real `.scanpkg` files plus unpacked mirrors

A `.scanpkg` is a ZIP (custom extension) in metres, right-handed, Z up, X along the
main wall, Y outward.

> The contract is frozen and shared with the iOS producer. Neither side changes it
> unilaterally — see [`../shared/docs/CONTRACT_CHANGE_PROPOSALS.md`](../shared/docs/CONTRACT_CHANGE_PROPOSALS.md).

## What it does today

Imports a `.scanpkg` and creates **wall + floor + second wall + proxies** as native
geometry, with group hierarchy and undo. Includes the **HtmlDialog** UI (Scans /
Scene / Components / Settings), a project browser with a configurable folder, cache
and states, a **hybrid component library** (real `.skp` or primitive) with proxy
replacement by `mountType`, a deterministic internal API (`place_component` /
`replace_proxy`), **PLY mesh** import, `.rbz` packaging and an Export Diagnostic
Report. Architecture: [`../docs/architecture/sketchup.md`](../docs/architecture/sketchup.md).

## Structure

```
src/scan_to_sketchup.rb   Extension registrar (+ the SketchUp version guard)
src/scan_to_sketchup/     loader, scanpkg/, geometry/, cloud/, commands/, ui/, logging/
components/               Bundled component library index
tests/                    Minitest suites for the pure logic (never load SketchUp)
tools/rbz_writer.rb       Pure-Ruby ZIP writer used by `rake build`
Rakefile                  test · test:integration · build · mock:serve
```

## Loading it from source, inside SketchUp

Copy or symlink `src/` into SketchUp's `Plugins` folder, or from the Ruby Console:

```ruby
load "/absolute/path/to/sketchup-extension/src/scan_to_sketchup.rb"
```

Then **Extensions › Scan To SketchUp**:

- **Open Project Browser** — the HtmlDialog (Scans / Scene / Components / Settings)
- **Import Scan Package** — imports a `.scanpkg` and builds wall / floor / wall + proxies
- **Toggle Proxies** — show or hide proxy objects
- **Import Reference Mesh** — the optional PLY reference mesh
- **Run Diagnostics (Fixture)** — imports a fixture and checks surfaces and proxies
- **Export Diagnostic Report** — writes a technical report to the log folder

**Ctrl+Z / Cmd+Z** reverts each operation — import, placement, replacement — in a
single step.

Note that the pure-Ruby tests need a *system* Ruby: SketchUp embeds its own
interpreter and does not expose a command-line `ruby`. On Windows, RubyInstaller
works; macOS and Linux ship one.

## Where things are written

| | Windows | macOS |
|---|---|---|
| Logs | `%APPDATA%\ScanToSketchUp\logs\` | `~/Library/Application Support/ScanToSketchUp/logs/` |
| Cache | `%LOCALAPPDATA%\ScanToSketchUp\cache` | `~/Library/Caches/ScanToSketchUp` |
| Session | the cache folder, `session.json` | same |

The session file holds cloud tokens when signed in, and is removed on sign-out.

## Contract

The `.scanpkg` contract in [`../shared`](../shared) is frozen and shared with the iOS
producer. Neither side changes it unilaterally: a limitation becomes a `CP-XXXX`
proposal in
[`../shared/docs/CONTRACT_CHANGE_PROPOSALS.md`](../shared/docs/CONTRACT_CHANGE_PROPOSALS.md),
and ships only once both sides accept it and the version bumps.

## License

Apache-2.0, like most of this repository — see [`../LICENSES.md`](../LICENSES.md).
Note that `../backend/` is AGPL-3.0 and `../shared/` is CC0.
