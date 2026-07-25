# .scanpkg Format Specification — v0.1.3

Normative contract shared between the **ScanToSketchUp iOS scanner** (producer) and the
**SketchUp Windows extension** (consumer). This document is the source of truth. The JSON Schemas in
[`shared/schemas/`](../schemas) are enforceable; where this prose and the schemas disagree, the schemas win.

> **Versioning policy.** `formatVersion` is `0.1.3`. Any **incompatible** change (removing/renaming a
> required field, changing units, changing the coordinate system, changing a `const`) **must** bump the
> version. Additive, backward-compatible fields may be added within `0.1.x`. Consumers must reject a
> package whose major version they do not understand.
>
> **0.1.1 (additive, CP-0001):** adds the optional top-level `openings[]` array (windows/doors). A
> consumer that ignores it still imports valid, hole-less walls; every `0.1.0` package stays valid.
>
> **0.1.2 (additive, CP-0005):** adds the optional `surface.polygonM` outline for non-rectangular
> floors/walls. A consumer that ignores it still imports the `widthM`×`heightM` rectangle; every
> `0.1.1` package stays valid.
>
> **0.1.3 (additive, CP-0004):** adds the optional `object_model.usdz` member — the scan's native
> USDZ model (RoomPlan export) — plus the manifest pointer `objectModelFile`. Lets the iOS app
> restore its 3D preview after a cloud round-trip; SketchUp may import it natively (2023.1+) or
> ignore it. Every `0.1.2` package stays valid.

---

## 1. Container

A `.scanpkg` file is a **ZIP archive** with a custom extension. Minimum layout:

```
sample.scanpkg
├── manifest.json          (required)
├── scene.json             (required)
├── measurements.json      (required)
├── reference_mesh.ply     (required)
├── preview.png            (optional)
├── object_model.usdz      (optional; 0.1.3, CP-0004 — native USDZ model of the scan)
└── photos/                (optional; may be empty)
```

A valid package MUST open as a ZIP and MUST contain the four required members. Consumers should treat
unknown members as opaque and preserve them if re-writing.

### 1.1 Integrity sidecar (optional)

The producer MAY write, **next to** the package, a sidecar file named `<package>.scanpkg.sha256` in
`sha256sum` format (`<hex>  <filename>\n`) containing the SHA-256 of the whole `.scanpkg`. It is not
inside the zip (a package cannot hash itself). Consumers:

- If the sidecar exists, they SHOULD verify the package hash matches before importing.
- If it is absent (e.g. Google Drive is still syncing, or an older producer), they MUST proceed without
  it — the sidecar is advisory, never required. This keeps the check additive within `0.1.0`.

---

## 2. Units and coordinate system

- **Units:** meters. Everywhere. (`units: "meters"` is a `const`.)
- **Handedness:** right-handed.
- **Axes semantics:**
  - **X** — horizontal, along the **main wall**.
  - **Y** — perpendicular, pointing **outward from the main wall** (into the room / toward the scanner).
  - **Z** — up.
- **Origin (`originM`):** the bottom of the corner where the two walls meet (or, for a single wall, the
  bottom-left corner of the main wall). Recommended `[0, 0, 0]`.

All vectors are JSON arrays of exactly three numbers `[x, y, z]`.

> **iOS note.** ARKit is Y-up, right-handed. The scanner normalizes ARKit space into this Z-up frame
> before export (see `Geometry/CoordinateNormalizer`). Raw ARKit transform matrices are **never**
> exported — only explicit `originM` + axis vectors + scalar dimensions, to avoid ambiguity.

---

## 3. `manifest.json`

| Field | Type | Notes |
|---|---|---|
| `format` | string | Constant `"scanpkg"`. |
| `formatVersion` | string | SemVer, e.g. `"0.1.0"`. |
| `scanId` | string | UUID. |
| `projectName` | string | Human-readable. |
| `createdAt` | string | ISO-8601 date-time. |
| `units` | string | Constant `"meters"`. |
| `status` | string | `"draft"` or `"complete"`. |
| `sceneFile` | string | Constant `"scene.json"`. |
| `meshFile` | string | Constant `"reference_mesh.ply"`. |
| `measurementsFile` | string | Constant `"measurements.json"`. |
| `previewFile` | string | Optional; defaults to `"preview.png"`. |
| `objectModelFile` | string | Optional (0.1.3, CP-0004); present only when the `object_model.usdz` member exists. |
| `generator` | object | `{ name, version }`. |

The optional `checksumSHA256` (if present) is the SHA-256 of the packaged file. The exporter also
computes and reports this checksum out-of-band; it is not required inside the manifest.

---

## 4. `scene.json`

Top-level: `formatVersion`, `units`, `coordinateSystem`, `originM`, `surfaces[]`, `objects[]`.

`coordinateSystem` is fixed for 0.1.0:
```json
{ "handedness": "right", "xSemantic": "wall-horizontal", "ySemantic": "wall-outward", "zSemantic": "up" }
```

> **Partial scans.** A package may describe as little as a single wall plus a floor. Only the surfaces
> that were actually captured are present; there is no "closed room" requirement. Consumers must handle
> a missing second wall, corner, or ceiling gracefully. Every surface/object carries a `confidence`
> (`0..1`) and a `source` so the consumer can flag low-confidence geometry instead of assuming it is
> exact. The `sample-single-wall` fixture exercises this path.

### 4.1 Surfaces

Planar elements (walls, floor, ceiling). Each surface is an oriented rectangle:

| Field | Type | Meaning |
|---|---|---|
| `id` | string | Stable identifier, e.g. `wall_main`. |
| `type` | string | `wall` \| `floor` \| `ceiling` \| `surface`. |
| `originM` | vec3 | A corner of the rectangle (the `uAxis`/`vAxis` origin). |
| `normal` | vec3 | Unit outward normal. |
| `uAxis` | vec3 | Unit in-plane axis; `widthM` is measured along it. |
| `vAxis` | vec3 | Unit in-plane axis; `heightM` is measured along it. |
| `widthM` | number | Extent along `uAxis`. |
| `heightM` | number | Extent along `vAxis`. |
| `thicknessM` | number | Wall thickness (0 allowed, e.g. floor). |
| `source` | string | `measured` \| `inferred` \| `manual`. |
| `confidence` | number | `0..1`. |
| `polygonM` | vec3[]? | **Optional (0.1.2, CP-0005).** True outline of a non-rectangular floor/wall — an ordered ring (≥3) of coplanar points in the scene frame. See below. |

Convention: `uAxis`, `vAxis`, `normal` form a right-handed orthonormal basis with `cross(uAxis, vAxis) == normal`.
The four corners are `originM`, `+uAxis*widthM`, `+uAxis*widthM +vAxis*heightM`, `+vAxis*heightM`.

> **Non-rectangular surfaces (`polygonM`, 0.1.2, CP-0005).** A floor or wall whose real shape isn't a
> rectangle (an L-shaped/triangular floor, a wall with a slanted top) carries its true outline in the
> optional `polygonM`: an ordered ring of ≥3 coplanar points **in the scene frame** (same frame as
> `originM`), no closing point (implicit). When present, the consumer builds that polygon face
> (`add_face`); when absent it falls back to the `widthM`×`heightM` rectangle. The rectangle fields stay
> required (bounding box + fallback), so a consumer that ignores `polygonM` still imports a valid
> rectangular surface. The producer emits it **only** when the surface is meaningfully non-rectangular
> (polygon area < 0.98 × bounding-box area); rectangles omit the key. Openings (§4.3) are still subtracted
> on top of the polygon face.

> **Thickness direction (0.1.x convention — additive clarification).** The sign of a surface `normal`
> does **not** reliably point toward the room: across captures the interior can fall on either side of a
> wall's normal. So a consumer must **not** extrude `thicknessM` along a fixed `±normal`. Instead, the
> solid grows on the side **opposite the interior/floor**, determined by geometry:
>
> ```
> room  = a reference point of the interior (e.g. floor center, or the mean of surface origins)
> d     = dot(room − surface.originM, surface.normal)
> body  = extrude the face by  (d > 0 ? −normal : +normal) * thicknessM   // always away from the room
> ```
>
> This keeps the wall body behind the visible face regardless of the stored normal's sign.

### 4.2 Objects (proxy)

Bounding boxes for volumes protruding from surfaces. In 0.1.0 there was no object recognition — all
proxies were `unknown_box`. Since **0.1.2** the RoomPlan producer passes the raw
`CapturedRoom.Object.Category` case through as `type` (camelCase, e.g. `bathtub`, `bed`, `chair`,
`dishwasher`, `fireplace`, `oven`, `refrigerator`, `sink`, `sofa`, `stairs`, `storage`, `stove`,
`table`, `television`, `toilet`, `washerDryer`), falling back to `unknown_box` only when
unclassified. The value set is **open** (a future iOS may add cases): consumers MUST treat an
unrecognized `type` exactly like `unknown_box` (render the proxy box). See CP-0006 in
`CONTRACT_CHANGE_PROPOSALS.md`.

| Field | Type | Meaning |
|---|---|---|
| `id` | string | e.g. `proxy_001`. |
| `type` | string | RoomPlan category (camelCase, open set) or `unknown_box` when unclassified. Unknown values = `unknown_box`. |
| `centerM` | vec3 | Box center. |
| `xAxis`,`yAxis`,`zAxis` | vec3 | Unit box axes (orthonormal). |
| `dimensionsM` | vec3 | Full extents `[x, y, z]` along the box axes. |
| `source` | string | `measured` \| `inferred` \| `manual`. |
| `confidence` | number | `0..1`. |

### 4.3 Openings (0.1.1, CP-0001)

Optional top-level `openings[]`: windows/doors/openings cut into walls. Each opening is an oriented
rectangle in the **same scene frame** as surfaces (so a consumer reuses its surface-rectangle math),
plus a `hostSurfaceId` hint. Absent in `0.1.0` packages; a consumer that ignores it still imports
valid, hole-less walls.

| Field | Type | Meaning |
|---|---|---|
| `id` | string | e.g. `window_001`. |
| `type` | string | `window` \| `door` \| `opening`. |
| `hostSurfaceId` | string | `id` of the wall this cuts into. `""` when unknown → the consumer falls back to geometric projection onto the best-containing wall. |
| `originM` | vec3 | A corner of the rectangle (the `uAxis`/`vAxis` origin). |
| `normal` | vec3 | Unit normal; matches the host wall's outward normal. |
| `uAxis` | vec3 | Unit in-plane axis; `widthM` measured along it. |
| `vAxis` | vec3 | Unit in-plane axis; `heightM` measured along it (usually `+Z`). |
| `widthM` | number | Extent along `uAxis`. |
| `heightM` | number | Extent along `vAxis`. |
| `source` | string | `measured` \| `inferred` \| `manual`. |
| `confidence` | number | `0..1`. |

Same basis convention as surfaces: `cross(uAxis, vAxis) == normal`, right-handed, corners are
`originM`, `+uAxis*widthM`, `+uAxis*widthM +vAxis*heightM`, `+vAxis*heightM`.

**Consumer contract.** For each opening: resolve the host wall (by `hostSurfaceId`, else geometric
projection), project the rectangle onto its face, and subtract it through the wall's full thickness
(a zero-depth through-cut). Openings whose host cannot be resolved are skipped (log, don't crash).
`depthM` (reveal/frame depth) is intentionally **not** in `0.1.1`; if added later it stays optional.

---

## 5. `measurements.json`

Manual control measurements used to verify metric scale.

Top-level: `formatVersion`, `units`, `controls[]`, optional `scaleCorrection`.

Each control: `id`, `label`, optional `pointAM`/`pointBM`, `capturedM`, optional `realM`,
`absoluteErrorM`, `percentError`, and `verificationStatus` (`pending` \| `verified` \| `failed`).

- `absoluteErrorM = abs(capturedM - realM)`
- `percentError = 100 * (capturedM - realM) / realM`

**Scale is never corrected silently.** A `scaleCorrection` object (`originalValueM`, `realValueM`,
`correctionFactor = realValueM/originalValueM`, `confirmedBy`, `confirmedAt`, `applied`) is written
**only** after explicit user confirmation. It records who confirmed and when, and whether the factor
was applied to the exported geometry.

---

## 6. `reference_mesh.ply`

ASCII PLY (`format ascii 1.0`) in the same Z-up meters frame. Header declares `element vertex` and
`element face` with `property list uchar int vertex_indices`. It is a coarse reference/canvas mesh, not
a photorealistic reconstruction.

---

## 7. Reference fixtures

Both are generated reproducibly by [`scripts/generate_fixture.py`](../../scripts/generate_fixture.py),
mirrored unpacked under `shared/examples/<name>/`, and shipped with a `.sha256` sidecar. Validate any
package with [`scripts/validate_scanpkg.py`](../../scripts/validate_scanpkg.py).

- **`sample-wall-corner.scanpkg`** — full corner: main wall 4.0×2.5 m, floor, perpendicular wall
  2.0×2.5 m, two proxy boxes.
- **`sample-single-wall.scanpkg`** — partial scan: main wall 4.0×2.5 m + floor, **no** second wall or
  corner, one proxy box. Use it to test the optional-second-wall / partial-scan path.

## 8. Versioning

See [`CONTRACT_CHANGE_PROPOSALS.md`](CONTRACT_CHANGE_PROPOSALS.md) — the only place to request contract
changes. `0.1.0` is frozen; additive changes bump `0.1.x`, incompatible changes bump the major.
