#!/usr/bin/env python3
"""Generate the synthetic .scanpkg fixtures used to unblock the SketchUp/Windows team.

Produces, deterministically, for each fixture in the registry:
  shared/examples/<name>.scanpkg   (zip with custom extension)
  shared/examples/<name>/           (same content, unpacked)
  shared/examples/<name>.scanpkg.sha256  (optional integrity sidecar)

Every document is validated against the shared JSON Schemas before it is written.

Usage:
  python scripts/generate_fixture.py
"""

from __future__ import annotations

import hashlib
import shutil
import sys
from pathlib import Path

import scanpkg_lib as lib

EXAMPLES_DIR = lib.REPO_ROOT / "shared" / "examples"


def _write_fixture(fixture: dict) -> int:
    name = fixture["name"]
    scene = fixture["scene"]
    manifest = fixture["manifest"]
    measurements = fixture["measurements"]

    try:
        lib.validate_documents(manifest, scene, measurements)
    except Exception as exc:  # noqa: BLE001
        print(f"ERROR: {name} failed schema validation:\n{exc}", file=sys.stderr)
        return 1

    members = lib.package_members(scene=scene, manifest=manifest, measurements=measurements)

    pkg_path = EXAMPLES_DIR / f"{name}.scanpkg"
    unpacked_dir = EXAMPLES_DIR / name

    lib.write_package(members, pkg_path)
    if unpacked_dir.exists():
        shutil.rmtree(unpacked_dir)
    lib.write_unpacked(members, unpacked_dir)

    sha = hashlib.sha256(pkg_path.read_bytes()).hexdigest()
    # Integrity sidecar: "<sha>  <filename>\n" (sha256sum format).
    (EXAMPLES_DIR / f"{name}.scanpkg.sha256").write_text(f"{sha}  {name}.scanpkg\n")

    print(f"Wrote {pkg_path.relative_to(lib.REPO_ROOT)}  ({len(members)} members)")
    print(f"      {unpacked_dir.relative_to(lib.REPO_ROOT)}/")
    print(f"      SHA-256: {sha}")
    return 0


def main() -> int:
    EXAMPLES_DIR.mkdir(parents=True, exist_ok=True)
    rc = 0
    for fixture in lib.fixtures():
        rc |= _write_fixture(fixture)
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
