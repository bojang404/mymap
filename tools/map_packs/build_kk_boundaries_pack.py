#!/usr/bin/env python3
"""Build Khon Kaen District (Amphoe) + Subdistrict (Tambon) administrative boundaries pack.

Extracts Khon Kaen polygons (ADM1_PCODE == 'TH40') from cached HDX COD-AB
`tha_admin_boundaries.geojson.zip`, simplifies rings with Douglas-Peucker for
fast low-RAM MapLibre rendering, and writes `build_map_packs/kk_admin_boundaries.geojson.gz`.
"""

from __future__ import annotations

import gzip
import json
import math
import zipfile
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
ADMIN_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "tha_admin_boundaries.geojson.zip"
OUTPUT_GZ = REPO_ROOT / "build_map_packs" / "kk_admin_boundaries.geojson.gz"


def _perp_dist(pt: list[float], a: list[float], b: list[float]) -> float:
    dx = b[0] - a[0]
    dy = b[1] - a[1]
    if dx == 0.0 and dy == 0.0:
        return math.hypot(pt[0] - a[0], pt[1] - a[1])
    t = max(0.0, min(1.0, ((pt[0] - a[0]) * dx + (pt[1] - a[1]) * dy) / (dx * dx + dy * dy)))
    return math.hypot(pt[0] - (a[0] + t * dx), pt[1] - (a[1] + t * dy))


def simplify_ring(ring: list[list[float]], eps: float) -> list[list[float]]:
    if len(ring) <= 5:
        return [[round(p[0], 5), round(p[1], 5)] for p in ring]
    # Iterative Douglas-Peucker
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
    out = [[round(ring[i][0], 5), round(ring[i][1], 5)] for i in range(len(ring)) if keep[i]]
    if len(out) < 4:
        return [[round(p[0], 5), round(p[1], 5)] for p in ring[:4]]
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


def is_khon_kaen(props: dict[str, Any]) -> bool:
    for k in ("adm1_pcode", "ADM1_PCODE", "adm1_name", "ADM1_EN", "adm1_name1", "ADM1_TH"):
        v = str(props.get(k) or "").strip()
        if v == "TH40" or "Khon Kaen" in v or "ขอนแก่น" in v:
            return True
    return False


def main() -> None:
    features: list[dict[str, Any]] = []
    with zipfile.ZipFile(ADMIN_ZIP, "r") as zf:
        # Amphoe (admin2)
        d2 = json.loads(zf.read("tha_admin2.geojson").decode("utf-8"))
        dist_count = 0
        for feat in d2.get("features", []):
            props = feat.get("properties") or {}
            if not is_khon_kaen(props):
                continue
            name_th = str(props.get("adm2_name1") or props.get("ADM2_TH") or props.get("adm2_name") or "").strip()
            features.append(
                {
                    "type": "Feature",
                    "geometry": simplify_geom(feat["geometry"], eps=0.0005),
                    "properties": {"level": "district", "name": f"อ.{name_th}" if name_th and not name_th.startswith("อ.") else name_th},
                }
            )
            dist_count += 1

        # Tambon (admin3)
        d3 = json.loads(zf.read("tha_admin3.geojson").decode("utf-8"))
        tambon_count = 0
        for feat in d3.get("features", []):
            props = feat.get("properties") or {}
            if not is_khon_kaen(props):
                continue
            name_th = str(props.get("adm3_name1") or props.get("ADM3_TH") or props.get("adm3_name") or "").strip()
            features.append(
                {
                    "type": "Feature",
                    "geometry": simplify_geom(feat["geometry"], eps=0.00035),
                    "properties": {"level": "tambon", "name": f"ต.{name_th}" if name_th and not name_th.startswith("ต.") else name_th},
                }
            )
            tambon_count += 1

    fc = {"type": "FeatureCollection", "features": features}
    OUTPUT_GZ.parent.mkdir(parents=True, exist_ok=True)
    raw = json.dumps(fc, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    with gzip.open(OUTPUT_GZ, "wb", compresslevel=9) as f:
        f.write(raw)

    size_kb = OUTPUT_GZ.stat().st_size / 1024
    print(f"[done] Wrote {dist_count} districts + {tambon_count} tambons -> {OUTPUT_GZ} ({size_kb:.1f} KB)")


if __name__ == "__main__":
    main()
