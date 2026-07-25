"""Validate the accuracy-summary aggregation (scripts/summarize_accuracy.py) against
real .scanpkg fixtures already in the repo. See ACCURACY_VALIDATION_PLAN.md.

Run:  pytest tests/ -v
"""

from __future__ import annotations

import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

import scanpkg_lib as lib  # noqa: E402
import summarize_accuracy as acc  # noqa: E402

EXAMPLES = REPO_ROOT / "shared" / "examples"


def test_collect_rows_reads_verified_controls():
    paths = [EXAMPLES / "sample-wall-corner.scanpkg", EXAMPLES / "sample-single-wall.scanpkg"]
    rows = acc.collect_rows(paths)
    # Both fixtures ship one verified control each (scanpkg_lib.build_measurements()).
    assert len(rows) == 2
    for r in rows:
        assert r["status"] == "verified"
        assert r["capturedM"] == 4.02
        assert r["realM"] == 4.00


def test_collect_rows_skips_pending_controls(tmp_path):
    scene = lib.build_scene()
    manifest = lib.build_manifest(scan_id="99999999-0000-4000-8000-000000000000")
    measurements = {
        "formatVersion": lib.FORMAT_VERSION,
        "units": "meters",
        "controls": [{
            "id": "ctrl_pending", "label": "Sin medir todavía", "capturedM": 2.0,
            "verificationStatus": "pending",
        }],
    }
    pkg_path = tmp_path / "pending.scanpkg"
    lib.write_package(lib.package_members(scene=scene, manifest=manifest, measurements=measurements),
                      pkg_path)

    rows = acc.collect_rows([pkg_path])
    assert rows == []


def test_summarize_computes_expected_stats():
    rows = [
        {"percentError": 0.5}, {"percentError": -1.0}, {"percentError": 1.5}, {"percentError": 2.5},
    ]
    s = acc.summarize(rows)
    assert s["n"] == 4
    assert s["mean_abs_pct"] == (0.5 + 1.0 + 1.5 + 2.5) / 4
    assert s["mean_signed_pct"] == (0.5 - 1.0 + 1.5 + 2.5) / 4
    assert s["pass_rate_1pct"] == 0.5    # |0.5| and |-1.0| pass @1%
    assert s["pass_rate_2pct"] == 0.75   # everything but 2.5 passes @2%


def test_print_report_handles_empty_rows(capsys):
    acc.print_report([])
    out = capsys.readouterr().out
    assert "No hay medidas de control" in out


def test_main_runs_clean_on_repo_fixtures(capsys):
    argv = ["summarize_accuracy.py",
           str(EXAMPLES / "sample-wall-corner.scanpkg"), str(EXAMPLES / "sample-single-wall.scanpkg")]
    code = acc.main(argv)
    assert code == 0
    out = capsys.readouterr().out
    assert "N = 2" in out
