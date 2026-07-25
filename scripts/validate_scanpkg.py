#!/usr/bin/env python3
"""Validate a .scanpkg package against the frozen 0.1.0 contract.

Checks that:
  - the file opens as a zip and no member is corrupt,
  - all required members are present,
  - manifest.json / scene.json / measurements.json validate against the schemas,
  - the manifest's declared file names match the package contents,
then prints the SHA-256 of the package.

Usage:
  python scripts/validate_scanpkg.py path/to/file.scanpkg
"""

from __future__ import annotations

import hashlib
import sys
from pathlib import Path

import scanpkg_lib as lib


def validate(path: Path) -> list[str]:
    errors: list[str] = []
    try:
        pkg = lib.read_package(path)
    except Exception as exc:  # noqa: BLE001
        return [str(exc)]

    manifest = pkg["manifest"]
    try:
        lib.validate_documents(manifest, pkg["scene"], pkg["measurements"])
    except Exception as exc:  # noqa: BLE001
        errors.append(f"schema validation: {exc}")

    # Manifest self-consistency: declared files must exist in the package.
    for key in ("sceneFile", "meshFile", "measurementsFile"):
        name = manifest.get(key)
        if name and name not in pkg["members"]:
            errors.append(f"manifest.{key} points to missing member '{name}'")

    return errors


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    path = Path(argv[1])
    if not path.exists():
        print(f"ERROR: no such file: {path}", file=sys.stderr)
        return 2

    errors = validate(path)
    if errors:
        print(f"INVALID: {path}")
        for e in errors:
            print(f"  - {e}")
        return 1

    sha = hashlib.sha256(path.read_bytes()).hexdigest()
    print(f"VALID: {path}")
    print(f"SHA-256: {sha}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
