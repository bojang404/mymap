#!/usr/bin/env python3
"""Build nationwide 77-province villages/communities pack (`th_all_villages.json.gz`)
by merging OSM PBF place nodes + HDX HOTOSM populated places and spatially joining
every point with all 7,425 tambon polygons from `tha_admin_boundaries.geojson.zip`.

Output:
  - `build_map_packs/th_all_villages.json.gz`
"""

from __future__ import annotations

import gzip
import json
import math
import zipfile
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = REPO_ROOT / "tools" / "map_packs" / ".cache"
PBF_PLACES_JSON = CACHE_DIR / "pbf_th_places.json"
HDX_PLACES_ZIP = CACHE_DIR / "hotosm_tha_populated_places_osm_geojson.zip"
ADMIN_ZIP = CACHE_DIR / "tha_admin_boundaries.geojson.zip"
OUT_GZ = REPO_ROOT / "build_map_packs" / "th_all_villages.json.gz"

CELL_DEG = 0.1


def point_in_ring(lon: float, lat: float, ring: list[list[float]]) -> bool:
    inside = False
    n = len(ring)
    j = n - 1
    for i in range(n):
        xi, yi = ring[i][0], ring[i][1]
        xj, yj = ring[j][0], ring[j][1]
        if ((yi > lat) != (yj > lat)) and (
            lon < (xj - xi) * (lat - yi) / ((yj - yi) or 1e-12) + xi
        ):
            inside = not inside
        j = i
    return inside


def point_in_polygon(lon: float, lat: float, poly: list[list[list[float]]]) -> bool:
    if not poly or not point_in_ring(lon, lat, poly[0]):
        return False
    for hole in poly[1:]:
        if point_in_ring(lon, lat, hole):
            return False
    return True


def geom_polys_and_bbox(geom: dict[str, Any]) -> tuple[list[list[list[list[float]]]], tuple[float, float, float, float]]:
    gtype = geom.get("type")
    coords = geom.get("coordinates") or []
    polys = [coords] if gtype == "Polygon" else (coords if gtype == "MultiPolygon" else [])
    min_lon, min_lat, max_lon, max_lat = 180.0, 90.0, -180.0, -90.0
    for poly in polys:
        if not poly:
            continue
        for pt in poly[0]:
            x, y = pt[0], pt[1]
            if x < min_lon:
                min_lon = x
            if x > max_lon:
                max_lon = x
            if y < min_lat:
                min_lat = y
            if y > max_lat:
                max_lat = y
    return polys, (min_lon, min_lat, max_lon, max_lat)


def load_admin3_index() -> tuple[list[dict[str, Any]], dict[tuple[int, int], list[int]]]:
    print("[admin3] Loading 7,425 tambon polygons ...")
    with zipfile.ZipFile(ADMIN_ZIP, "r") as zf:
        a3 = json.loads(zf.read("tha_admin3.geojson").decode("utf-8"))

    records: list[dict[str, Any]] = []
    grid: dict[tuple[int, int], list[int]] = defaultdict(list)

    for feat in a3.get("features", []):
        props = feat.get("properties") or {}
        polys, bbox = geom_polys_and_bbox(feat.get("geometry") or {})
        if not polys:
            continue
        idx = len(records)
        pcode = str(props.get("adm1_srcid") or "").strip().upper()
        prov = str(props.get("adm1_name1") or props.get("adm1_name") or "").strip()
        amp = str(props.get("adm2_name1") or props.get("adm2_name") or "").strip()
        tam = str(props.get("adm3_name1") or props.get("adm3_name") or "").strip()
        # Strip leading prefixes if any
        for pfx in ("จังหวัด", "จ."):
            if prov.startswith(pfx):
                prov = prov[len(pfx):].strip()
        for pfx in ("อำเภอ", "อ.", "เขต"):
            if amp.startswith(pfx) and pcode != "TH10":
                amp = amp[len(pfx):].strip()
        for pfx in ("ตำบล", "ต.", "แขวง"):
            if tam.startswith(pfx):
                tam = tam[len(pfx):].strip()

        records.append({
            "pcode": pcode,
            "prov": prov,
            "amp": amp,
            "tam": tam,
            "bbox": bbox,
            "polys": polys,
        })
        min_lon, min_lat, max_lon, max_lat = bbox
        cx0 = math.floor(min_lon / CELL_DEG)
        cx1 = math.floor(max_lon / CELL_DEG)
        cy0 = math.floor(min_lat / CELL_DEG)
        cy1 = math.floor(max_lat / CELL_DEG)
        for cx in range(cx0, cx1 + 1):
            for cy in range(cy0, cy1 + 1):
                grid[(cx, cy)].append(idx)

    print(f"[admin3] Indexed {len(records)} tambons into {len(grid)} grid cells")
    return records, grid


def lookup_admin3(
    lon: float,
    lat: float,
    records: list[dict[str, Any]],
    grid: dict[tuple[int, int], list[int]],
) -> dict[str, Any] | None:
    cx = math.floor(lon / CELL_DEG)
    cy = math.floor(lat / CELL_DEG)
    for idx in grid.get((cx, cy), ()):
        rec = records[idx]
        min_lon, min_lat, max_lon, max_lat = rec["bbox"]
        if not (min_lon <= lon <= max_lon and min_lat <= lat <= max_lat):
            continue
        for poly in rec["polys"]:
            if point_in_polygon(lon, lat, poly):
                return rec
    return None


def extract_point(geom: dict[str, Any] | None) -> tuple[float, float] | None:
    if not geom:
        return None
    gtype = geom.get("type")
    coords = geom.get("coordinates")
    if not coords:
        return None
    if gtype == "Point" and len(coords) >= 2:
        return float(coords[0]), float(coords[1])
    if gtype == "Polygon" and coords and coords[0]:
        ring = coords[0]
        return (sum(p[0] for p in ring) / len(ring), sum(p[1] for p in ring) / len(ring))
    if gtype == "MultiPolygon" and coords and coords[0] and coords[0][0]:
        ring = coords[0][0]
        return (sum(p[0] for p in ring) / len(ring), sum(p[1] for p in ring) / len(ring))
    return None


def normalize_place_type(raw: str) -> str:
    t = raw.strip().lower()
    if t in ("city", "town", "village", "hamlet", "suburb", "neighbourhood", "quarter"):
        return t
    return "village"


def main() -> None:
    records, grid = load_admin3_index()

    raw_places: list[tuple[str, str, str, str, float, float]] = []

    if PBF_PLACES_JSON.exists():
        pbf_list = json.loads(PBF_PLACES_JSON.read_text(encoding="utf-8"))
        print(f"[pbf] Loaded {len(pbf_list)} place nodes from {PBF_PLACES_JSON.name}")
        for item in pbf_list:
            name = str(item.get("name") or "").strip()
            if not name:
                continue
            raw_places.append((
                str(item.get("id") or ""),
                name,
                str(item.get("name_en") or "").strip(),
                normalize_place_type(str(item.get("place_type") or "village")),
                float(item["lat"]),
                float(item["lng"]),
            ))

    if HDX_PLACES_ZIP.exists():
        with zipfile.ZipFile(HDX_PLACES_ZIP, "r") as zf:
            gname = next(n for n in zf.namelist() if n.endswith(".geojson"))
            data = json.loads(zf.read(gname).decode("utf-8"))
        feats = data.get("features", [])
        print(f"[hdx] Loaded {len(feats)} populated places from {HDX_PLACES_ZIP.name}")
        for idx, feat in enumerate(feats):
            pt = extract_point(feat.get("geometry"))
            if not pt:
                continue
            lon, lat = pt
            props = feat.get("properties") or {}
            name = str(props.get("name:th") or props.get("name") or "").strip()
            name_en = str(props.get("name:en") or "").strip()
            if not name and name_en:
                name = name_en
            if not name:
                continue
            osm_id = str(props.get("osm_id") or f"hdx_{idx}")
            ptype = normalize_place_type(str(props.get("place") or "village"))
            raw_places.append((f"hdx_{osm_id}", name, name_en, ptype, lat, lon))

    seen: set[str] = set()
    out_items: list[dict[str, Any]] = []
    prov_counts: Counter[str] = Counter()
    matched_admin = 0

    for idx, (src_id, name, name_en, ptype, lat, lon) in enumerate(raw_places):
        # Basic Thailand bounds filter
        if not (5.5 <= lat <= 20.6 and 97.2 <= lon <= 105.8):
            continue
        dedup_key = f"{name.lower()}|{round(lat, 3)}|{round(lon, 3)}"
        if dedup_key in seen:
            continue
        seen.add(dedup_key)

        adm = lookup_admin3(lon, lat, records, grid)
        display_name = name
        search_extra = name_en
        if adm is not None:
            matched_admin += 1
            prov_counts[adm["pcode"]] += 1
            if adm["pcode"] == "TH10":
                suffix = f"แขวง{adm['tam']} เขต{adm['amp']} กทม."
            else:
                suffix = f"ต.{adm['tam']} อ.{adm['amp']} จ.{adm['prov']}"
            if adm["prov"] not in display_name and adm["tam"] not in display_name:
                display_name = f"{name} {suffix}"
            extra_parts = [p for p in (name_en, adm["tam"], adm["amp"], adm["prov"]) if p]
            search_extra = " ".join(extra_parts)

        clean_id = f"thv_{src_id}" if src_id else f"thv_{idx}"
        out_items.append({
            "id": clean_id,
            "name": display_name,
            "name_en": search_extra,
            "place_type": ptype,
            "lat": round(lat, 6),
            "lng": round(lon, 6),
        })

    out_items.sort(key=lambda x: (x["name"], x["id"]))
    OUT_GZ.parent.mkdir(parents=True, exist_ok=True)
    raw_bytes = json.dumps(out_items, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    with gzip.open(OUT_GZ, "wb", compresslevel=9) as gz:
        gz.write(raw_bytes)

    gz_mb = OUT_GZ.stat().st_size / (1024 * 1024)
    print(
        f"[done] Wrote {OUT_GZ}: {len(out_items):,} nationwide villages/places "
        f"({matched_admin:,} matched to 7,425 tambons across {len(prov_counts)} provinces) | "
        f"raw={len(raw_bytes) / (1024 * 1024):.2f} MB, gzip={gz_mb:.2f} MB"
    )


if __name__ == "__main__":
    main()
