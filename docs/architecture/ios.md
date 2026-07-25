# ScanToSketchUp iOS — Architecture

## 1. Purpose

Native iOS app for remodeling crews. It scans a **local section** of a home (a wall, a corner, a
technical area, or a free section) using LiDAR, extracts a small metric geometry (floor, main wall,
optional second wall / corner / upper bound, proxy boxes), lets the user add a **manual control
measurement**, and exports a `.scanpkg` package. The user saves that package via the iOS Files sheet
(e.g. into Google Drive). The `.scanpkg` contract is frozen and consumed by a separate SketchUp
extension on Windows — see [`shared/docs/SCANPKG_SPEC.md`](shared/docs/SCANPKG_SPEC.md).

The goal is a **metric 3D canvas**, not a digital twin.

## 2. Layered architecture

Dependencies point **downward** only. Nothing below the UI layer imports SwiftUI; nothing below AR
imports ARKit. This keeps geometry, domain and serialization **testable without an ARSession**.

```
┌───────────────────────────────────────────────┐
│ UI (SwiftUI)   Features/{Projects,Scanner,      │  Views + ViewModels
│                ScanReview,Export}               │
├───────────────────────────────────────────────┤
│ AR capture     AR/{ARSessionController,          │  imports ARKit/RealityKit
│                MeshCollector, MeshRenderer,      │  (device-only)
│                DeviceCapabilityService}          │
├───────────────────────────────────────────────┤
│ Geometry       Geometry/{PlaneDetector,          │  deterministic, pure Swift
│                SurfaceBuilder, CoordinateNormalizer,│  NO ARKit import
│                MeasurementEngine, GeometryTypes} │
├───────────────────────────────────────────────┤
│ Domain         Models/ (Codable structs)         │  no framework deps
├───────────────────────────────────────────────┤
│ Serialization  Export/{SceneJSONEncoder,         │  Codable -> JSON/PLY
│                PLYExporter}                       │
├───────────────────────────────────────────────┤
│ Packaging &    Export/{ScanPackageBuilder,        │  builds .scanpkg (zip)
│ Export         FileExportService, ExportDestination,│ + exporters
│                ScanPackageExporter}               │
├───────────────────────────────────────────────┤
│ Persistence    Persistence/ (local JSON store)    │
└───────────────────────────────────────────────┘
```

### Why geometry is isolated from ARKit
`AR/` converts raw `ARMeshAnchor` data into plain arrays (`[SIMD3<Float>]` vertices/normals, face
indices, transforms) and hands them to `Geometry/`. `Geometry/` never touches ARKit types, so plane
detection, coordinate normalization and measurement can be unit-tested on any machine (including CI and
the simulator) by feeding synthetic point/plane data.

## 3. Coordinate normalization (the #1 risk)

ARKit world space is **Y-up, right-handed**. The exported `.scanpkg` frame is **Z-up, right-handed**,
with X along the main wall and Y outward from it (see the spec). `Geometry/CoordinateNormalizer`:

1. Picks the main wall and floor from detected planes.
2. Builds a target basis: `X = wall horizontal`, `Z = up (against gravity)`, `Y = X × Z` (outward).
3. Chooses the origin (bottom of the wall corner / intersection).
4. Transforms every point, surface axis and object axis into that basis.

We **never export raw 4×4 matrices** — only `originM`, unit axis vectors, and scalar dimensions. This
avoids handedness/column-order ambiguity for the Windows consumer.

## 4. Export abstraction

```swift
protocol ScanPackageExporter {
    func export(packageURL: URL) async throws
}
```

Implementations:
- `SystemDocumentExporter` — presents the iOS document picker (`UIDocumentPicker` / `.fileExporter`);
  the user chooses Google Drive (or any provider) through Files.
- `LocalDebugExporter` — copies the package to a known sandbox/Documents location for debugging.
- *(future)* `GoogleDriveApiExporter` — direct Drive API upload. Adding it requires **no changes** to
  the scanning or packaging modules; only a new type conforming to the protocol.

`ExportDestination` enumerates user-facing choices (Files, Local debug, …future Drive API…).
`ScanPackageBuilder` assembles the zip in the sandbox, verifies all required members exist, and
computes the SHA-256 before handing the URL to an exporter.

## 5. Data flow

```
ARSession ─► MeshCollector ─► [vertices/normals/faces/transforms] ─► PlaneDetector
   ─► SurfaceBuilder ─► CoordinateNormalizer ─► Models(Surface/ProxyObject/Measurement)
   ─► SceneJSONEncoder + PLYExporter ─► ScanPackageBuilder(.scanpkg) ─► ScanPackageExporter
```

The **same** `ScanPackageBuilder` is used by the synthetic vertical slice (Phase 1) and by the real
ARKit pipeline (Phase 2), so the contract is validated long before LiDAR integration.

## 6. Contract parity

The Swift `SceneJSONEncoder` and the Python `scripts/generate_fixture.py` must both emit JSON that
validates against the **same** schemas in `shared/schemas/`. Those schemas — not either implementation
— are the source of truth.
