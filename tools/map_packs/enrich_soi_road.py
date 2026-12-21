#!/usr/bin/env python3
"""Enrich map-pack JSON files with ``soi`` and ``road`` fields.

Road/soi names come from the local Longdo batch reverse-geocode cache
(``fetch_longdo_reverse_cache.py``). When Longdo has no usable road/soi name
(or only returns a housing-estate/village label that is not a road), the
nearest OSM named highway within ``--osm-fallback-meters`` is used instead.
Everything else is left as an empty string: values are never guessed.

Usage:
    python tools/map_packs/enrich_soi_road.py                 # dry-run stats
    python tools/map_packs/enrich_soi_road.py --apply         # rewrite JSONs
    python tools/map_packs/enrich_soi_road.py --apply --report-soi road_report.json
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sqlite3
import sys
import tempfile
from collections import Counter
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_FILES = (
    REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json",
    REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json",
    REPO_ROOT / "assets" / "map_packs" / "th_justice_agencies.json",
)
DEFAULT_LONGDO_CACHE = Path(
    os.environ.get("TEMP", os.environ.get("TMP", "/tmp"))
) / "opencode" / "longdo_reverse_cache.sqlite"
DEFAULT_OSM_CACHE = Path(
    os.environ.get("TEMP", os.environ.get("TMP", "/tmp"))
) / "opencode" / "osm_nearest_cache.sqlite"

SOI_MARKERS = ("ซอย", "ซ.", "ซยอ", "soi ")
ROAD_PREFIXES = ("ถนน", "ถ.", "ทางหลวง", "วงเวียน")
ROAD_CODE_HINTS = ("อบจ.", "รพช", "ขก.", "กส.", "ลย.", "มค.", "นค.", "ชย.", "บร.")


def coord_key(lat: float, lng: float) -> str:
    return f"{lat:.6f},{lng:.6f}"


def normalize_space(value: str) -> str:
    return re.sub(r"\s+", " ", value).strip()


def classify_longdo(value: str | None) -> tuple[str, str] | None:
    """Return ``(field, full_name)`` for a trustworthy Longdo ``road`` value.

    Longdo sometimes returns a housing-estate or village name in its ``road``
    field (e.g. ``หมู่บ้านรัตนธานี``). Those are not soi/road names, so return
    ``None`` and let the OSM fallback look for a nearby real road instead.
    """
    if not value:
        return None
    v = normalize_space(value)
    if not v:
        return None
    low = v.lower()
    if low.startswith("ซยอ"):
        v = "ซอย" + v[4:].lstrip()
        low = v.lower()
    if "ซอย" in v or low.startswith("soi") or low.startswith("ซ."):
        return "soi", v
    if v.startswith(ROAD_PREFIXES):
        return "road", v
    # Rural roads named by their two endpoints, e.g. "บ.น้ำชำ-บ.โนนสะอาด".
    if v.startswith("บ.") and re.search(r"\s*[-–]\s*", v):
        return "road", v
    # Road/highway codes without an explicit "ถนน" prefix.
    if v.startswith(("ขก.", "กส.", "ลย.", "รพช")) or any(h in v for h in ROAD_CODE_HINTS):
        return "road", v
    return None


def classify_osm(name: str) -> tuple[str, str]:
    v = normalize_space(name)
    low = v.lower()
    if "ซอย" in v or low.startswith("soi") or low.startswith("ซ."):
        return "soi", v
    return "road", v


def load_longdo(path: Path) -> dict[str, str]:
    if not path.exists():
        raise FileNotFoundError(f"Longdo cache not found: {path}")
    conn = sqlite3.connect(str(path))
    try:
        return {coord: road for coord, road in conn.execute("SELECT coord, road FROM reverse_cache")}
    finally:
        conn.close()


def load_osm(path: Path) -> dict[str, tuple[str, float, str]]:
    if not path.exists():
        raise FileNotFoundError(f"OSM cache not found: {path}")
    conn = sqlite3.connect(str(path))
    try:
        return {
            coord: (name, float(dist), kind)
            for coord, name, kind, dist in conn.execute(
                "SELECT coord, nearest_name, nearest_kind, nearest_dist FROM osm_nearest"
            )
        }
    finally:
        conn.close()


def resolve_address(
    coord: str,
    longdo: dict[str, str],
    osm: dict[str, tuple[str, float, str]],
    osm_fallback_meters: float,
) -> tuple[str, str, str]:
    """Return ``(soi, road, source)`` for one coordinate."""
    raw_longdo = longdo.get(coord)
    picked = classify_longdo(raw_longdo)
    if picked is not None:
        return (picked[1] if picked[0] == "soi" else ""), (picked[1] if picked[0] == "road" else ""), "longdo"

    osm_item = osm.get(coord)
    if osm_item is not None:
        name, dist, _kind = osm_item
        if name and dist <= osm_fallback_meters:
            field, full_name = classify_osm(name)
            source = "osm_fallback" if normalize_space(raw_longdo or "") else "osm_only"
            return (full_name if field == "soi" else ""), (full_name if field == "road" else ""), source
    return "", "", "empty"


def enrich_file(
    path: Path,
    longdo: dict[str, str],
    osm: dict[str, tuple[str, float, str]],
    osm_fallback_meters: float,
    apply: bool,
) -> dict:
    original = json.loads(path.read_text(encoding="utf-8"))
    updated: list[dict] = []
    stats = Counter()
    samples: dict[str, list[str]] = {"soi": [], "road": [], "empty": []}
    rejected_longdo: Counter[str] = Counter()

    for item in original:
        coord = coord_key(float(item["lat"]), float(item["lng"]))
        raw_longdo = normalize_space(longdo.get(coord) or "")
        if raw_longdo and classify_longdo(raw_longdo) is None:
            rejected_longdo[raw_longdo] += 1
        soi, road, source = resolve_address(coord, longdo, osm, osm_fallback_meters)
        stats[source] += 1
        if soi:
            stats["filled_soi"] += 1
            if len(samples["soi"]) < 8:
                samples["soi"].append(f"{item.get('name', '')} -> {soi}")
        elif road:
            stats["filled_road"] += 1
            if len(samples["road"]) < 8:
                samples["road"].append(f"{item.get('name', '')} -> {road}")
        else:
            if len(samples["empty"]) < 5:
                samples["empty"].append(f"{item.get('name', '')} ({raw_longdo or '-'})")

        new_item: dict = {}
        for key, value in item.items():
            if key in ("soi", "road"):
                continue
            new_item[key] = value
            if key == "place_type":
                new_item["soi"] = soi
                new_item["road"] = road
        if "soi" not in new_item:
            new_item["soi"] = soi
            new_item["road"] = road
        updated.append(new_item)

    if len(updated) != len(original):
        raise AssertionError("entry count changed")
    for before, after in zip(original, updated):
        for key, value in before.items():
            if key not in ("soi", "road") and after.get(key) != value:
                raise AssertionError(f"existing field changed: {key}")
        if not isinstance(after.get("soi"), str) or not isinstance(after.get("road"), str):
            raise AssertionError("soi/road must be strings")

    if apply:
        payload = json.dumps(updated, ensure_ascii=False, separators=(",", ":"))
        tmp_fd, tmp_name = tempfile.mkstemp(prefix=path.name + ".", dir=str(path.parent))
        try:
            with os.fdopen(tmp_fd, "w", encoding="utf-8", newline="") as fh:
                fh.write(payload)
            os.replace(tmp_name, path)
        finally:
            if os.path.exists(tmp_name):
                os.unlink(tmp_name)

    return {
        "file": path.name,
        "count": len(updated),
        "stats": dict(stats),
        "rejected_longdo_top": rejected_longdo.most_common(8),
        "samples": samples,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--files", nargs="*", type=Path, default=list(DEFAULT_FILES))
    parser.add_argument("--longdo-cache", type=Path, default=DEFAULT_LONGDO_CACHE)
    parser.add_argument("--osm-cache", type=Path, default=DEFAULT_OSM_CACHE)
    parser.add_argument("--osm-fallback-meters", type=float, default=60.0)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--report-soi", type=Path, default=None)
    args = parser.parse_args()

    longdo = load_longdo(args.longdo_cache)
    osm = load_osm(args.osm_cache)
    print(
        f"longdo_cache={len(longdo)} osm_cache={len(osm)} "
        f"osm_fallback_meters={args.osm_fallback_meters} apply={args.apply}",
        flush=True,
    )

    reports = []
    for path in args.files:
        report = enrich_file(path, longdo, osm, args.osm_fallback_meters, args.apply)
        reports.append(report)
        print(f"\n== {report['file']} n={report['count']} ==")
        print("stats:", report["stats"])
        print("rejected longdo:", report["rejected_longdo_top"])
        for key in ("soi", "road", "empty"):
            print(f"{key} samples:", *report["samples"][key], sep="\n  ")

    if args.report_soi:
        args.report_soi.parent.mkdir(parents=True, exist_ok=True)
        args.report_soi.write_text(json.dumps(reports, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"\nreport -> {args.report_soi}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
