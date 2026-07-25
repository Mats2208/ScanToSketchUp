"""Shared helpers for building and validating .scanpkg packages (format 0.1.0).

Pure Python standard library plus `jsonschema` for validation. This module is the
single source of truth for the synthetic fixture geometry and is imported by
`generate_fixture.py`, `validate_scanpkg.py` and the pytest suite.

Coordinate system (frozen for 0.1.0):
  - units: meters
  - right-handed, Z up
  - X: horizontal along the main wall
  - Y: outward from the main wall
  - origin: bottom of the corner where the two walls meet
"""

from __future__ import annotations

import json
import zipfile
from pathlib import Path

FORMAT_VERSION = "0.1.0"
GENERATOR = {"name": "ScanToSketchUp iOS", "version": "0.1.0"}

# Deterministic values so the fixture is byte-reproducible.
FIXTURE_SCAN_ID = "11111111-2222-4333-8444-555555555555"
FIXTURE_CREATED_AT = "2026-01-01T12:00:00Z"

REQUIRED_MEMBERS = [
    "manifest.json",
    "scene.json",
    "measurements.json",
    "reference_mesh.ply",
]

REPO_ROOT = Path(__file__).resolve().parent.parent
SCHEMA_DIR = REPO_ROOT / "shared" / "schemas"


# --------------------------------------------------------------------------- #
# Minimal vector helpers (no numpy dependency).
# --------------------------------------------------------------------------- #
def add(a, b):
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]


def scale(a, s):
    return [a[0] * s, a[1] * s, a[2] * s]


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]


def norm(a):
    return dot(a, a) ** 0.5


# --------------------------------------------------------------------------- #
# Scene construction.
# --------------------------------------------------------------------------- #
def build_scene() -> dict:
    """Wall/corner scene: main wall 4.0x2.5, floor, perpendicular wall 2.0x2.5,
    and two axis-aligned proxy boxes."""
    surfaces = [
        {
            # Main wall in the X-Z plane at Y=0, normal points outward (-Y).
            "id": "wall_main",
            "type": "wall",
            "originM": [0.0, 0.0, 0.0],
            "normal": [0.0, -1.0, 0.0],
            "uAxis": [1.0, 0.0, 0.0],
            "vAxis": [0.0, 0.0, 1.0],
            "widthM": 4.0,
            "heightM": 2.5,
            "thicknessM": 0.10,
            "source": "measured",
            "confidence": 0.92,
        },
        {
            # Floor in the X-Y plane at Z=0, normal points up (+Z).
            "id": "floor",
            "type": "floor",
            "originM": [0.0, 0.0, 0.0],
            "normal": [0.0, 0.0, 1.0],
            "uAxis": [1.0, 0.0, 0.0],
            "vAxis": [0.0, 1.0, 0.0],
            "widthM": 4.0,
            "heightM": 2.0,
            "thicknessM": 0.0,
            "source": "measured",
            "confidence": 0.88,
        },
        {
            # Second wall in the Y-Z plane at X=0, perpendicular to main wall,
            # normal points into the room (+X).
            "id": "wall_second",
            "type": "wall",
            "originM": [0.0, 0.0, 0.0],
            "normal": [1.0, 0.0, 0.0],
            "uAxis": [0.0, 1.0, 0.0],
            "vAxis": [0.0, 0.0, 1.0],
            "widthM": 2.0,
            "heightM": 2.5,
            "thicknessM": 0.10,
            "source": "measured",
            "confidence": 0.85,
        },
    ]

    objects = [
        {
            # Panel/box against the main wall.
            "id": "proxy_001",
            "type": "unknown_box",
            "centerM": [1.20, 0.18, 1.10],
            "xAxis": [1.0, 0.0, 0.0],
            "yAxis": [0.0, 1.0, 0.0],
            "zAxis": [0.0, 0.0, 1.0],
            "dimensionsM": [0.70, 0.18, 1.05],
            "source": "measured",
            "confidence": 0.70,
        },
        {
            # Tank/box near the corner on the floor.
            "id": "proxy_002",
            "type": "unknown_box",
            "centerM": [0.35, 0.90, 0.30],
            "xAxis": [1.0, 0.0, 0.0],
            "yAxis": [0.0, 1.0, 0.0],
            "zAxis": [0.0, 0.0, 1.0],
            "dimensionsM": [0.40, 0.50, 0.60],
            "source": "measured",
            "confidence": 0.66,
        },
    ]

    return _scene_envelope(surfaces, objects)


def _scene_envelope(surfaces, objects) -> dict:
    return {
        "formatVersion": FORMAT_VERSION,
        "units": "meters",
        "coordinateSystem": {
            "handedness": "right",
            "xSemantic": "wall-horizontal",
            "ySemantic": "wall-outward",
            "zSemantic": "up",
        },
        "originM": [0.0, 0.0, 0.0],
        "surfaces": surfaces,
        "objects": objects,
    }


def build_single_wall_scene() -> dict:
    """Partial scan: main wall 4.0x2.5 + floor, NO second wall / corner, one proxy.
    Exercises the optional-second-wall path for the SketchUp consumer."""
    surfaces = [
        {
            "id": "wall_main",
            "type": "wall",
            "originM": [0.0, 0.0, 0.0],
            "normal": [0.0, -1.0, 0.0],
            "uAxis": [1.0, 0.0, 0.0],
            "vAxis": [0.0, 0.0, 1.0],
            "widthM": 4.0,
            "heightM": 2.5,
            "thicknessM": 0.10,
            "source": "measured",
            "confidence": 0.90,
        },
        {
            "id": "floor",
            "type": "floor",
            "originM": [0.0, 0.0, 0.0],
            "normal": [0.0, 0.0, 1.0],
            "uAxis": [1.0, 0.0, 0.0],
            "vAxis": [0.0, 1.0, 0.0],
            "widthM": 4.0,
            "heightM": 1.5,
            "thicknessM": 0.0,
            "source": "measured",
            "confidence": 0.84,
        },
    ]
    objects = [
        {
            "id": "proxy_001",
            "type": "unknown_box",
            "centerM": [2.00, 0.20, 0.90],
            "xAxis": [1.0, 0.0, 0.0],
            "yAxis": [0.0, 1.0, 0.0],
            "zAxis": [0.0, 0.0, 1.0],
            "dimensionsM": [0.80, 0.20, 1.20],
            "source": "measured",
            "confidence": 0.68,
        },
    ]
    return _scene_envelope(surfaces, objects)


def build_single_wall_with_opening_scene() -> dict:
    """Same as build_single_wall_scene() plus one centered window cut into
    wall_main. Exercises the SketchUp consumer's openings[] host-lookup + real
    geometry cut (CP-0001, 0.1.1) -- there is no real .scanpkg with a window
    yet, so this synthetic fixture is the dev/test vehicle for that path."""
    scene = build_single_wall_scene()
    scene["formatVersion"] = "0.1.1"
    scene["openings"] = [
        {
            "id": "window_001",
            "type": "window",
            "hostSurfaceId": "wall_main",
            # x in [1.4, 2.6] subset of wall_main's [0, 4]; z in [0.9, 1.9]
            # subset of [0, 2.5] -- well inside the wall, clear of any edge.
            "originM": [1.4, 0.0, 0.9],
            "normal": [0.0, -1.0, 0.0],
            "uAxis": [1.0, 0.0, 0.0],
            "vAxis": [0.0, 0.0, 1.0],
            "widthM": 1.2,
            "heightM": 1.0,
            "source": "measured",
            "confidence": 0.9,
        }
    ]
    return scene


def build_room_furniture_scene() -> dict:
    """Wall-corner room populated with RoomPlan-classified furniture (CP-0006 /
    BLG-13). Since 0.1.2 the iOS producer passes the raw `CapturedRoom.Object.Category`
    case through as `objects[].type` ("chair", "table", "storage", ...), falling back
    to "unknown_box" only when unclassified. This synthetic fixture is the dev/test
    vehicle for the SketchUp consumer's category -> generic-component mapping,
    covering: classified objects (one rotated 90deg), the low-confidence fallback,
    and the unclassified fallback.

    Object local frames mirror the REAL producer (ARKit convention, PR #81 finding):
    the local +Y axis points to world up (scene +Z) and dimensionsM is
    [width, HEIGHT, depth]. The consumer's upright_frame remaps any convention, but
    the fixture must represent what actually ships."""
    scene = build_scene()
    scene["formatVersion"] = "0.1.2"
    # ARKit-style local frame: xAxis along world X, yAxis = world UP (+Z),
    # zAxis completes the right-handed frame (world -Y).
    axes = {"xAxis": [1.0, 0.0, 0.0], "yAxis": [0.0, 0.0, 1.0], "zAxis": [0.0, -1.0, 0.0]}
    # Same frame rotated 90deg in plan: local x runs along world +Y.
    axes_rot = {"xAxis": [0.0, 1.0, 0.0], "yAxis": [0.0, 0.0, 1.0], "zAxis": [1.0, 0.0, 0.0]}
    scene["objects"] = [
        # Dining table, room center, high confidence. dims = [width, HEIGHT, depth].
        {"id": "proxy_001", "type": "table", "centerM": [2.0, 1.0, 0.375],
         **axes, "dimensionsM": [1.40, 0.75, 0.80],
         "source": "measured", "confidence": 0.9},
        # Chair tucked at the table, high confidence.
        {"id": "proxy_002", "type": "chair", "centerM": [2.0, 1.65, 0.45],
         **axes, "dimensionsM": [0.45, 0.90, 0.50],
         "source": "measured", "confidence": 0.9},
        # Sofa against the second wall, rotated 90deg in plan (exercises the
        # oriented transform: its long local x runs along world +Y).
        {"id": "proxy_003", "type": "sofa", "centerM": [0.45, 1.0, 0.40],
         **axes_rot, "dimensionsM": [1.80, 0.80, 0.85],
         "source": "measured", "confidence": 0.9},
        # Tall cabinet against the main wall, medium confidence.
        {"id": "proxy_004", "type": "storage", "centerM": [3.5, 0.22, 0.90],
         **axes, "dimensionsM": [0.80, 1.80, 0.40],
         "source": "measured", "confidence": 0.6},
        # Low-confidence chair: consumer should fall back to the proxy box.
        # 0.2 sits under the consumer's 0.25 threshold (PR #81 lowered it from 0.5).
        {"id": "proxy_005", "type": "chair", "centerM": [3.3, 1.55, 0.45],
         **axes, "dimensionsM": [0.45, 0.90, 0.50],
         "source": "measured", "confidence": 0.2},
        # Unclassified volume: the legacy "unknown_box" path stays alive.
        {"id": "proxy_006", "type": "unknown_box", "centerM": [1.0, 1.7, 0.30],
         **axes, "dimensionsM": [0.40, 0.60, 0.50],
         "source": "measured", "confidence": 0.66},
    ]
    return scene


def build_measurements(captured: float = 4.02, real: float = 4.00) -> dict:
    """One control measurement across the main wall width (default 4.0 m real,
    4.02 m captured -> 0.5% error, verified within tolerance)."""
    abs_err = round(abs(captured - real), 6)
    pct_err = round(100.0 * (captured - real) / real, 6)
    return {
        "formatVersion": FORMAT_VERSION,
        "units": "meters",
        "controls": [
            {
                "id": "ctrl_wall_width",
                "label": "Main wall width",
                "pointAM": [0.0, 0.0, 0.05],
                "pointBM": [4.02, 0.0, 0.05],
                "capturedM": captured,
                "realM": real,
                "absoluteErrorM": abs_err,
                "percentError": pct_err,
                "verificationStatus": "verified",
            }
        ],
    }


def build_manifest(scan_id: str = FIXTURE_SCAN_ID,
                   project_name: str = "Sample Wall Corner",
                   created_at: str = FIXTURE_CREATED_AT) -> dict:
    return {
        "format": "scanpkg",
        "formatVersion": FORMAT_VERSION,
        "scanId": scan_id,
        "projectName": project_name,
        "createdAt": created_at,
        "units": "meters",
        "status": "complete",
        "sceneFile": "scene.json",
        "meshFile": "reference_mesh.ply",
        "measurementsFile": "measurements.json",
        "previewFile": "preview.png",
        "generator": GENERATOR,
    }


# --------------------------------------------------------------------------- #
# Reference mesh (ASCII PLY).
# --------------------------------------------------------------------------- #
def _rect_corners(origin, u_axis, v_axis, width, height):
    u = scale(u_axis, width)
    v = scale(v_axis, height)
    p0 = origin
    p1 = add(origin, u)
    p2 = add(add(origin, u), v)
    p3 = add(origin, v)
    return [p0, p1, p2, p3]


def _box_corners(center, x_axis, y_axis, z_axis, dims):
    hx = scale(x_axis, dims[0] / 2.0)
    hy = scale(y_axis, dims[1] / 2.0)
    hz = scale(z_axis, dims[2] / 2.0)
    corners = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                p = add(center, add(scale(hx, sx), add(scale(hy, sy), scale(hz, sz))))
                corners.append(p)
    return corners


def build_ply(scene: dict) -> str:
    vertices: list[list[float]] = []
    faces: list[list[int]] = []

    def add_quad(corners):
        base = len(vertices)
        vertices.extend(corners)
        faces.append([base + 0, base + 1, base + 2])
        faces.append([base + 0, base + 2, base + 3])

    def add_box(corners):
        base = len(vertices)
        vertices.extend(corners)
        # Corner index bit order: (sx, sy, sz) -> b2 b1 b0
        idx = {
            (-1, -1, -1): 0, (-1, -1, 1): 1, (-1, 1, -1): 2, (-1, 1, 1): 3,
            (1, -1, -1): 4, (1, -1, 1): 5, (1, 1, -1): 6, (1, 1, 1): 7,
        }
        quads = [
            [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1)],  # z-
            [(-1, -1, 1), (-1, 1, 1), (1, 1, 1), (1, -1, 1)],      # z+
            [(-1, -1, -1), (-1, -1, 1), (1, -1, 1), (1, -1, -1)],  # y-
            [(-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)],      # y+
            [(-1, -1, -1), (-1, 1, -1), (-1, 1, 1), (-1, -1, 1)],  # x-
            [(1, -1, -1), (1, -1, 1), (1, 1, 1), (1, 1, -1)],      # x+
        ]
        for q in quads:
            a, b, c, d = (base + idx[k] for k in q)
            faces.append([a, b, c])
            faces.append([a, c, d])

    for s in scene["surfaces"]:
        add_quad(_rect_corners(s["originM"], s["uAxis"], s["vAxis"], s["widthM"], s["heightM"]))
    for o in scene["objects"]:
        add_box(_box_corners(o["centerM"], o["xAxis"], o["yAxis"], o["zAxis"], o["dimensionsM"]))

    lines = [
        "ply",
        "format ascii 1.0",
        "comment ScanToSketchUp reference_mesh 0.1.0",
        f"element vertex {len(vertices)}",
        "property float x",
        "property float y",
        "property float z",
        f"element face {len(faces)}",
        "property list uchar int vertex_indices",
        "end_header",
    ]
    for v in vertices:
        lines.append(f"{v[0]:.6f} {v[1]:.6f} {v[2]:.6f}")
    for f in faces:
        lines.append(f"3 {f[0]} {f[1]} {f[2]}")
    return "\n".join(lines) + "\n"


def build_preview_png() -> bytes:
    """A tiny valid 1x1 opaque PNG (grey) used as a placeholder preview."""
    import struct
    import zlib

    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    sig = b"\x89PNG\r\n\x1a\n"
    ihdr = struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)  # 1x1, 8-bit, RGB
    raw = b"\x00\x80\x80\x80"  # one scanline: filter 0 + grey pixel
    idat = zlib.compress(raw)
    return sig + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


# --------------------------------------------------------------------------- #
# Package assembly (deterministic ZIP, custom .scanpkg extension).
# --------------------------------------------------------------------------- #
def package_members(scene: dict | None = None,
                    manifest: dict | None = None,
                    measurements: dict | None = None) -> dict:
    """Return {arcname: bytes} for every member of a package. Defaults to the
    wall-corner fixture for backward compatibility."""
    scene = scene if scene is not None else build_scene()
    manifest = manifest if manifest is not None else build_manifest()
    measurements = measurements if measurements is not None else build_measurements()
    members = {
        "manifest.json": _json_bytes(manifest),
        "scene.json": _json_bytes(scene),
        "measurements.json": _json_bytes(measurements),
        "reference_mesh.ply": build_ply(scene).encode("utf-8"),
        "preview.png": build_preview_png(),
        "photos/.gitkeep": b"",
    }
    return members


# --------------------------------------------------------------------------- #
# Fixture registry — the single source of truth for the example packages.
# --------------------------------------------------------------------------- #
def fixtures() -> list[dict]:
    """Every synthetic example package. Each entry: name, scene, manifest, measurements."""
    return [
        {
            "name": "sample-wall-corner",
            "scene": build_scene(),
            "manifest": build_manifest(
                scan_id=FIXTURE_SCAN_ID,
                project_name="Sample Wall Corner",
                created_at=FIXTURE_CREATED_AT),
            "measurements": build_measurements(),
        },
        {
            "name": "sample-single-wall",
            "scene": build_single_wall_scene(),
            "manifest": build_manifest(
                scan_id="66666666-7777-4888-8999-aaaaaaaaaaaa",
                project_name="Sample Single Wall",
                created_at=FIXTURE_CREATED_AT),
            "measurements": build_measurements(),
        },
        {
            "name": "sample-single-wall-opening",
            "scene": build_single_wall_with_opening_scene(),
            "manifest": build_manifest(
                scan_id="77777777-8888-4999-8aaa-bbbbbbbbbbbb",
                project_name="Sample Single Wall With Opening",
                created_at=FIXTURE_CREATED_AT),
            "measurements": build_measurements(),
        },
        {
            "name": "sample-room-furniture",
            "scene": build_room_furniture_scene(),
            "manifest": build_manifest(
                scan_id="88888888-9999-4aaa-8bbb-cccccccccccc",
                project_name="Sample Room Furniture",
                created_at=FIXTURE_CREATED_AT),
            "measurements": build_measurements(),
        },
    ]


def _json_bytes(obj: dict) -> bytes:
    return (json.dumps(obj, indent=2, sort_keys=False) + "\n").encode("utf-8")


def write_package(members: dict, out_path: Path) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED) as zf:
        for arcname in sorted(members):
            # Fixed timestamp for reproducibility.
            info = zipfile.ZipInfo(arcname, date_time=(2026, 1, 1, 12, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            zf.writestr(info, members[arcname])


def write_unpacked(members: dict, out_dir: Path) -> None:
    for arcname in sorted(members):
        target = out_dir / arcname
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(members[arcname])


# --------------------------------------------------------------------------- #
# Validation.
# --------------------------------------------------------------------------- #
def load_schema(name: str) -> dict:
    return json.loads((SCHEMA_DIR / name).read_text())


def validate_documents(manifest: dict, scene: dict, measurements: dict) -> None:
    """Raise jsonschema.ValidationError if any document is invalid."""
    import jsonschema

    jsonschema.validate(manifest, load_schema("manifest.schema.json"))
    jsonschema.validate(scene, load_schema("scene.schema.json"))
    jsonschema.validate(measurements, load_schema("measurements.schema.json"))


def read_package(path: Path) -> dict:
    """Open a .scanpkg, return {'members': {name: bytes}, 'manifest','scene','measurements'}."""
    with zipfile.ZipFile(path, "r") as zf:
        bad = zf.testzip()
        if bad is not None:
            raise ValueError(f"Corrupt zip member: {bad}")
        members = {name: zf.read(name) for name in zf.namelist()}
    missing = [m for m in REQUIRED_MEMBERS if m not in members]
    if missing:
        raise ValueError(f"Missing required members: {missing}")
    return {
        "members": members,
        "manifest": json.loads(members["manifest.json"]),
        "scene": json.loads(members["scene.json"]),
        "measurements": json.loads(members["measurements.json"]),
    }
