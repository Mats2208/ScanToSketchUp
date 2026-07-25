#!/usr/bin/env python3
"""Aggregate control measurements (captured vs. real) across one or more .scanpkg
packages into a single accuracy report — see ACCURACY_VALIDATION_PLAN.md.

Prints a per-control table plus a summary (mean/median/p90 of |percentError|, mean
signed percentError as a bias indicator, and pass-rate at 1%/2% tolerance — the two
numbers comparable against Canvas's published "within 1-2%" claim). Controls without
a `realM` yet (verificationStatus == "pending") are skipped.

Usage:
  python scripts/summarize_accuracy.py path/to/*.scanpkg
"""

from __future__ import annotations

import statistics
import sys
from pathlib import Path

import scanpkg_lib as lib


def collect_rows(paths: list[Path]) -> list[dict]:
    """One row per control with a real value, across all given packages."""
    rows: list[dict] = []
    for path in paths:
        pkg = lib.read_package(path)
        for control in pkg["measurements"].get("controls", []):
            if control.get("realM") is None:
                continue   # pending: no ground truth entered yet
            rows.append({
                "scan": path.name,
                "id": control["id"],
                "label": control["label"],
                "capturedM": control["capturedM"],
                "realM": control["realM"],
                "percentError": control["percentError"],
                "status": control["verificationStatus"],
            })
    return rows


def summarize(rows: list[dict]) -> dict:
    errors = [r["percentError"] for r in rows]
    abs_errors = [abs(e) for e in errors]
    return {
        "n": len(rows),
        "mean_abs_pct": statistics.mean(abs_errors),
        "median_abs_pct": statistics.median(abs_errors),
        "p90_abs_pct": _percentile(abs_errors, 90),
        "mean_signed_pct": statistics.mean(errors),
        "pass_rate_1pct": sum(1 for e in abs_errors if e <= 1.0) / len(rows),
        "pass_rate_2pct": sum(1 for e in abs_errors if e <= 2.0) / len(rows),
    }


def _percentile(values: list[float], pct: float) -> float:
    if len(values) == 1:
        return values[0]
    ordered = sorted(values)
    k = (pct / 100) * (len(ordered) - 1)
    lo, hi = int(k), min(int(k) + 1, len(ordered) - 1)
    frac = k - lo
    return ordered[lo] + (ordered[hi] - ordered[lo]) * frac


def print_report(rows: list[dict]) -> None:
    if not rows:
        print("No hay medidas de control con valor real todavía (todas 'pending' o ningún .scanpkg "
              "con controles). Ver ACCURACY_VALIDATION_PLAN.md para el protocolo de captura.")
        return

    print(f"{'scan':<28} {'control':<20} {'captured (m)':>12} {'real (m)':>10} "
          f"{'error %':>9}  status")
    print("-" * 92)
    for r in rows:
        print(f"{r['scan']:<28} {r['label']:<20} {r['capturedM']:>12.3f} {r['realM']:>10.3f} "
              f"{r['percentError']:>9.2f}  {r['status']}")

    s = summarize(rows)
    print()
    print(f"N = {s['n']}")
    print(f"|error %|  media={s['mean_abs_pct']:.2f}  mediana={s['median_abs_pct']:.2f}  "
          f"p90={s['p90_abs_pct']:.2f}")
    print(f"error % con signo (sesgo)  media={s['mean_signed_pct']:+.2f}")
    print(f"tasa de aprobación  @1%={s['pass_rate_1pct']*100:.0f}%  @2%={s['pass_rate_2pct']*100:.0f}%")


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__)
        return 2

    paths = [Path(p) for p in argv[1:]]
    missing = [p for p in paths if not p.exists()]
    if missing:
        for p in missing:
            print(f"ERROR: no such file: {p}", file=sys.stderr)
        return 2

    try:
        rows = collect_rows(paths)
    except Exception as exc:  # noqa: BLE001
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print_report(rows)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
