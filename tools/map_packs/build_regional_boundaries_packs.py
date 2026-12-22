#!/usr/bin/env python3
"""Build downloadable District (Amphoe) + Subdistrict (Tambon) boundary GeoJSON packs
for all 6 Thailand regions from cached HDX COD-AB `tha_admin_boundaries.geojson.zip`.

Outputs to `build_map_packs/`:
  - th_northeast_boundaries.geojson.gz
  - th_north_boundaries.geojson.gz
  - th_central_boundaries.geojson.gz
  - th_east_boundaries.geojson.gz
  - th_west_boundaries.geojson.gz
  - th_south_boundaries.geojson.gz
"""

from __future__ import annotations

import gzip
import json
import math
import zipfile
from collections import defaultdict
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
ADMIN_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "tha_admin_boundaries.geojson.zip"
OUT_DIR = REPO_ROOT / "build_map_packs"

# Official ISO/HDX ADM1_PCODE sets covering all 77 Thai provinces across 6 regions
REGION_PCODES: dict[str, set[str]] = {
    "th_northeast": {
        "TH30", "TH31", "TH32", "TH33", "TH34", "TH35", "TH36", "TH37", "TH38", "TH39",
        "TH40", "TH41", "TH42", "TH43", "TH44", "TH45", "TH46", "TH47", "TH48", "TH49",
    },
    "th_north": {
        "TH50", "TH51", "TH52", "TH53", "TH54", "TH55", "TH56", "TH57", "TH58",
        "TH60", "TH61", "TH62", "TH64", "TH65", "TH66", "TH67",
    },
    "th_central": {
        "TH10", "TH11", "TH12", "TH13", "TH14", "TH15", "TH16", "TH17", "TH18", "TH19",
        "TH26", "TH72", "TH73", "TH74", "TH75",
    },
    "th_east": {
        "TH20", "TH21", "TH22", "TH23", "TH24", "TH25", "TH27",
    },
    "th_west": {
        "TH63", "TH70", "TH71", "TH76", "TH77",
    },
    "th_south": {
        "TH80", "TH81", "TH82", "TH83", "TH84", "TH85", "TH86",
        "TH90", "TH91", "TH92", "TH93", "TH94", "TH95", "TH96",
    },
}

PCODE_TO_REGION: dict[str, str] = {
    code: reg for reg, codes in REGION_PCODES.items() for code in codes
}


def _perp_dist(pt: list[float], a: list[float], b: list[float]) -> float:
    dx = b[0] - a[0]
    dy = b[1] - a[1]
    if dx == 0.0 and dy == 0.0:
        return math.hypot(pt[0] - a[0], pt[1] - a[1])
    t = max(0.0, min(1.0, ((pt[0] - a[0]) * dx + (pt[1] - a[1]) * dy) / (dx * dx + dy * dy)))
    return math.hypot(pt[0] - (a[0] + t * dx), pt[1] - (a[1] + t * dy))


def simplify_ring(ring: list[list[float]], eps: float) -> list[list[float]]:
    if len(ring) <= 5:
        return [[round(p[0], 4), round(p[1], 4)] for p in ring]
    stack = [(0, len(ring) - 1)]
    keep = [False] * len(ring)
    keep[0] = True
    keep[-1] = True
    while stack:
        start, end = stack.pop()
        max_d = -1.0
        idx = -1
        for i in range(start + 1, end):
            d = _perp_dist(ring[i], ring[start], ring[end])
            if d > max_d:
                max_d = d
                idx = i
        if max_d > eps and idx != -1:
            keep[idx] = True
            stack.append((start, idx))
            stack.append((idx, end))
    out = [[round(ring[i][0], 4), round(ring[i][1], 4)] for i in range(len(ring)) if keep[i]]
    if len(out) < 4:
        return [[round(p[0], 4), round(p[1], 4)] for p in ring[:4]]
    if out[0] != out[-1]:
        out.append(out[0])
    return out


def simplify_geom(geom: dict[str, Any], eps: float) -> dict[str, Any]:
    gtype = geom.get("type")
    coords = geom.get("coordinates")
    if gtype == "Polygon":
        return {"type": "Polygon", "coordinates": [simplify_ring(r, eps) for r in coords]}
    if gtype == "MultiPolygon":
        return {
            "type": "MultiPolygon",
            "coordinates": [[simplify_ring(r, eps) for r in poly] for poly in coords],
        }
    return geom


def get_region(props: dict[str, Any]) -> str | None:
    for k in ("adm1_srcid", "adm1_pcode", "ADM1_PCODE"):
        v = str(props.get(k) or "").strip().upper()
        if v in PCODE_TO_REGION:
            return PCODE_TO_REGION[v]
    return None


def main() -> None:
    buckets: dict[str, list[dict[str, Any]]] = defaultdict(list)
    counts: dict[str, dict[str, int]] = defaultdict(lambda: {"d": 0, "t": 0})

    with zipfile.ZipFile(ADMIN_ZIP, "r") as zf:
        d2 = json.loads(zf.read("tha_admin2.geojson").decode("utf-8"))
        for feat in d2.get("features", []):
            props = feat.get("properties") or {}
            reg = get_region(props)
            if not reg:
                continue
            name_th = str(props.get("adm2_name1") or props.get("ADM2_TH") or props.get("adm2_name") or "").strip()
            buckets[reg].append(
                {
                    "type": "Feature",
                    "geometry": simplify_geom(feat["geometry"], eps=0.0008),
                    "properties": {
                        "level": "district",
                        "name": f"อ.{name_th}" if name_th and not name_th.startswith("อ.") else name_th,
                    },
                }
            )
            counts[reg]["d"] += 1

        d3 = json.loads(zf.read("tha_admin3.geojson").decode("utf-8"))
        for feat in d3.get("features", []):
            props = feat.get("properties") or {}
            reg = get_region(props)
            if not reg:
                continue
            name_th = str(props.get("adm3_name1") or props.get("ADM3_TH") or props.get("adm3_name") or "").strip()
            buckets[reg].append(
                {
                    "type": "Feature",
                    "geometry": simplify_geom(feat["geometry"], eps=0.00055),
                    "properties": {
                        "level": "tambon",
                        "name": f"ต.{name_th}" if name_th and not name_th.startswith("ต.") else name_th,
                    },
                }
            )
            counts[reg]["t"] += 1

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for reg in REGION_PCODES.keys():
        out_gz = OUT_DIR / f"{reg}_boundaries.geojson.gz"
        fc = {"type": "FeatureCollection", "features": buckets[reg]}
        raw = json.dumps(fc, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        with gzip.open(out_gz, "wb", compresslevel=9) as f:
            f.write(raw)
        mb = out_gz.stat().st_size / (1024 * 1024)
        print(
            f"[done] {out_gz.name:<36} | districts={counts[reg]['d']:3d} | "
            f"tambons={counts[reg]['t']:4d} | size={mb:.2f} MB"
        )


if __name__ == "__main__":
    main()
