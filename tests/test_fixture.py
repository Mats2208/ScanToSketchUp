"""Validate the synthetic sample-wall-corner.scanpkg fixture and the 0.1.0 contract.

Run:  pytest tests/ -v
"""

from __future__ import annotations

import sys
import zipfile
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

import scanpkg_lib as lib  # noqa: E402

EXAMPLES = REPO_ROOT / "shared" / "examples"
PKG_PATH = EXAMPLES / "sample-wall-corner.scanpkg"
UNPACKED_DIR = EXAMPLES / "sample-wall-corner"

ALL_FIXTURES = ["sample-wall-corner", "sample-single-wall"]

TOL = 1e-9


@pytest.fixture(scope="module")
def pkg():
    assert PKG_PATH.exists(), "Fixture missing; run: python scripts/generate_fixture.py"
    return lib.read_package(PKG_PATH)


@pytest.fixture(params=ALL_FIXTURES)
def any_pkg(request):
    path = EXAMPLES / f"{request.param}.scanpkg"
    assert path.exists(), f"{path} missing; run: python scripts/generate_fixture.py"
    data = lib.read_package(path)
    data["name"] = request.param
    data["path"] = path
    return data


# --------------------------------------------------------------------------- #
# Package structure
# --------------------------------------------------------------------------- #
def test_opens_as_zip():
    with zipfile.ZipFile(PKG_PATH, "r") as zf:
        assert zf.testzip() is None


def test_required_members_present(pkg):
    for member in lib.REQUIRED_MEMBERS:
        assert member in pkg["members"], f"missing {member}"


def test_documents_validate_against_schemas(pkg):
    # Raises on failure.
    lib.validate_documents(pkg["manifest"], pkg["scene"], pkg["measurements"])


def test_manifest_declares_existing_files(pkg):
    m = pkg["manifest"]
    assert m["format"] == "scanpkg"
    assert m["formatVersion"] == "0.1.0"
    assert m["units"] == "meters"
    for key in ("sceneFile", "meshFile", "measurementsFile"):
        assert m[key] in pkg["members"]


# --------------------------------------------------------------------------- #
# Structural checks across ALL fixtures
# --------------------------------------------------------------------------- #
def test_all_fixtures_open_and_validate(any_pkg):
    for member in lib.REQUIRED_MEMBERS:
        assert member in any_pkg["members"], f"{any_pkg['name']} missing {member}"
    lib.validate_documents(any_pkg["manifest"], any_pkg["scene"], any_pkg["measurements"])
    assert any_pkg["manifest"]["status"] == "complete"


def test_all_fixtures_axes_orthonormal(any_pkg):
    for s in any_pkg["scene"]["surfaces"]:
        u, v, n = s["uAxis"], s["vAxis"], s["normal"]
        assert lib.norm(u) == pytest.approx(1.0, abs=1e-6)
        assert lib.norm(v) == pytest.approx(1.0, abs=1e-6)
        assert lib.dot(u, v) == pytest.approx(0.0, abs=1e-6)
        assert lib.cross(u, v) == pytest.approx(n, abs=1e-6)


def test_sidecar_sha256_matches_package(any_pkg):
    import hashlib
    sidecar = any_pkg["path"].with_suffix(".scanpkg.sha256")
    assert sidecar.exists(), f"missing sidecar for {any_pkg['name']}"
    recorded = sidecar.read_text().split()[0]
    actual = hashlib.sha256(any_pkg["path"].read_bytes()).hexdigest()
    assert recorded == actual


def test_single_wall_has_no_second_wall():
    pkg = lib.read_package(EXAMPLES / "sample-single-wall.scanpkg")
    ids = {s["id"] for s in pkg["scene"]["surfaces"]}
    assert ids == {"wall_main", "floor"}
    assert "wall_second" not in ids
    assert len(pkg["scene"]["objects"]) == 1


# --------------------------------------------------------------------------- #
# Scene content (wall-corner)
# --------------------------------------------------------------------------- #
def test_scene_has_expected_surfaces(pkg):
    surfaces = {s["id"]: s for s in pkg["scene"]["surfaces"]}
    assert set(surfaces) == {"wall_main", "floor", "wall_second"}

    main = surfaces["wall_main"]
    assert main["type"] == "wall"
    assert main["widthM"] == pytest.approx(4.0)
    assert main["heightM"] == pytest.approx(2.5)

    second = surfaces["wall_second"]
    assert second["type"] == "wall"
    assert second["widthM"] == pytest.approx(2.0)
    assert second["heightM"] == pytest.approx(2.5)

    assert surfaces["floor"]["type"] == "floor"


def test_scene_has_two_proxy_objects(pkg):
    objects = pkg["scene"]["objects"]
    assert len(objects) == 2
    for o in objects:
        assert o["type"] == "unknown_box"
        assert len(o["dimensionsM"]) == 3
        assert all(d > 0 for d in o["dimensionsM"])
        assert 0.0 <= o["confidence"] <= 1.0


# --------------------------------------------------------------------------- #
# Coordinate-system stability
# --------------------------------------------------------------------------- #
def test_coordinate_system_is_frozen(pkg):
    cs = pkg["scene"]["coordinateSystem"]
    assert cs == {
        "handedness": "right",
        "xSemantic": "wall-horizontal",
        "ySemantic": "wall-outward",
        "zSemantic": "up",
    }


def test_surface_axes_are_orthonormal(pkg):
    for s in pkg["scene"]["surfaces"]:
        u, v, n = s["uAxis"], s["vAxis"], s["normal"]
        assert lib.norm(u) == pytest.approx(1.0, abs=1e-6)
        assert lib.norm(v) == pytest.approx(1.0, abs=1e-6)
        assert lib.norm(n) == pytest.approx(1.0, abs=1e-6)
        assert lib.dot(u, v) == pytest.approx(0.0, abs=1e-6)
        # normal must be perpendicular to the in-plane axes
        assert lib.dot(u, n) == pytest.approx(0.0, abs=1e-6)
        assert lib.dot(v, n) == pytest.approx(0.0, abs=1e-6)
        # right-handed: u x v == normal (up to sign it should equal +normal here)
        c = lib.cross(u, v)
        assert c == pytest.approx(n, abs=1e-6)


def test_walls_are_perpendicular(pkg):
    surfaces = {s["id"]: s for s in pkg["scene"]["surfaces"]}
    n_main = surfaces["wall_main"]["normal"]
    n_second = surfaces["wall_second"]["normal"]
    # Two perpendicular walls -> their normals are perpendicular.
    assert lib.dot(n_main, n_second) == pytest.approx(0.0, abs=1e-6)


# --------------------------------------------------------------------------- #
# Measurements / percent error
# --------------------------------------------------------------------------- #
def test_control_percent_error(pkg):
    ctrl = pkg["measurements"]["controls"][0]
    captured, real = ctrl["capturedM"], ctrl["realM"]
    expected_abs = abs(captured - real)
    expected_pct = 100.0 * (captured - real) / real
    assert ctrl["absoluteErrorM"] == pytest.approx(expected_abs, abs=1e-6)
    assert ctrl["percentError"] == pytest.approx(expected_pct, abs=1e-6)
    assert ctrl["verificationStatus"] == "verified"


def test_no_silent_scale_correction(pkg):
    # A scaleCorrection must never be present unless explicitly confirmed;
    # the fixture does not apply one.
    assert "scaleCorrection" not in pkg["measurements"]


# --------------------------------------------------------------------------- #
# Reproducibility & round-trip
# --------------------------------------------------------------------------- #
def test_unpacked_mirror_matches_package(pkg):
    for arcname, data in pkg["members"].items():
        target = UNPACKED_DIR / arcname
        assert target.exists(), f"unpacked missing {arcname}"
        assert target.read_bytes() == data, f"content mismatch in {arcname}"


def test_generation_is_deterministic(pkg):
    # Rebuilding the members in-memory must reproduce the packaged JSON bytes.
    members = lib.package_members()
    for name in ("manifest.json", "scene.json", "measurements.json", "reference_mesh.ply"):
        assert members[name] == pkg["members"][name], f"non-deterministic {name}"


def test_ply_header_wellformed(pkg):
    ply = pkg["members"]["reference_mesh.ply"].decode("utf-8")
    lines = ply.splitlines()
    assert lines[0] == "ply"
    assert lines[1] == "format ascii 1.0"
    vtx = next(l for l in lines if l.startswith("element vertex"))
    face = next(l for l in lines if l.startswith("element face"))
    n_vtx = int(vtx.split()[-1])
    n_face = int(face.split()[-1])
    assert n_vtx > 0 and n_face > 0
