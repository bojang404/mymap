#!/usr/bin/env python3
"""Build downloadable offline POI & village packs for all 6 Thailand regions
plus an All-Thailand pack from cached HDX HOTOSM Thailand GeoJSON zips.

Outputs to `build_map_packs/`:
  - th_northeast_pois.json.gz
  - th_north_pois.json.gz
  - th_central_pois.json.gz
  - th_east_pois.json.gz
  - th_west_pois.json.gz
  - th_south_pois.json.gz
  - th_all_pois.json.gz
"""

from __future__ import annotations

import gzip
import json
import zipfile
from collections import Counter
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = REPO_ROOT / "tools" / "map_packs" / ".cache"
PLACES_ZIP = CACHE_DIR / "hotosm_tha_populated_places_osm_geojson.zip"
POIS_ZIP = CACHE_DIR / "hotosm_tha_points_of_interest_osm_geojson.zip"
OUT_DIR = REPO_ROOT / "build_map_packs"

# (id, file_name, id_prefix, south, west, north, east)
REGIONS: list[tuple[str, str, str, float, float, float, float]] = [
    ("th_northeast", "th_northeast_pois.json.gz", "reg_ne_", 14.10, 100.80, 18.50, 105.70),
    ("th_north", "th_north_pois.json.gz", "reg_n_", 15.00, 97.30, 20.50, 101.40),
    ("th_central", "th_central_pois.json.gz", "reg_c_", 13.30, 99.60, 16.20, 101.40),
    ("th_east", "th_east_pois.json.gz", "reg_e_", 11.50, 100.80, 14.30, 103.00),
    ("th_west", "th_west_pois.json.gz", "reg_w_", 10.90, 98.10, 17.80, 100.20),
    ("th_south", "th_south_pois.json.gz", "reg_s_", 5.60, 98.00, 11.10, 102.20),
    ("th_all", "th_all_pois.json.gz", "reg_all_", 5.50, 97.30, 20.55, 105.75),
]

CATEGORY_MAP: dict[str, str] = {
    "townhall": "government",
    "government": "government",
    "police": "government",
    "fire_station": "government",
    "post_office": "government",
    "public_building": "government",
    "community_centre": "government",
    "courthouse": "justice",
    "prison": "justice",
    "place_of_worship": "temple",
    "monastery": "temple",
    "school": "school",
    "college": "school",
    "university": "school",
    "kindergarten": "school",
    "fuel": "fuel",
    "hospital": "hospital",
    "clinic": "hospital",
    "doctors": "hospital",
    "pharmacy": "hospital",
    "health_post": "hospital",
    "marketplace": "market",
    "supermarket": "market",
    "mall": "market",
    "department_store": "market",
    "convenience": "market",
    "bank": "market",
    "atm": "market",
    "bus_station": "market",
    "station": "market",
    "restaurant": "restaurant",
    "fast_food": "restaurant",
    "food_court": "restaurant",
    "cafe": "cafe",
    "coffee_shop": "cafe",
    "hotel": "lodging",
    "motel": "lodging",
    "guest_house": "lodging",
    "hostel": "lodging",
    "resort": "lodging",
    "car": "auto",
    "car_repair": "auto",
    "motorcycle": "auto",
    "motorcycle_repair": "auto",
    "tyres": "auto",
    "charging_station": "auto",
    "attraction": "tourism",
    "viewpoint": "tourism",
    "museum": "tourism",
    "park": "tourism",
}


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


def main() -> None:
    # Load all Thailand places + POIs once
    all_items: list[tuple[str, str, str, str, float, float]] = []

    with zipfile.ZipFile(PLACES_ZIP, "r") as zf:
        gname = next(n for n in zf.namelist() if n.endswith(".geojson"))
        data = json.loads(zf.read(gname).decode("utf-8"))
        for idx, feat in enumerate(data.get("features", [])):
            pt = extract_point(feat.get("geometry"))
            if not pt:
                continue
            lon, lat = pt
            props = feat.get("properties") or {}
            name = str(props.get("name:th") or props.get("name") or "").strip()
            name_en = str(props.get("name:en") or "").strip()
            if not name:
                continue
            ptype = str(props.get("place") or "village").strip().lower()
            if ptype not in ("city", "town", "village", "hamlet", "suburb", "neighbourhood"):
                ptype = "village"
            osm_id = props.get("osm_id") or f"p{idx}"
            all_items.append((f"pl_{osm_id}", name, name_en, ptype, lat, lon))

    with zipfile.ZipFile(POIS_ZIP, "r") as zf:
        gname = next(n for n in zf.namelist() if n.endswith(".geojson"))
        data = json.loads(zf.read(gname).decode("utf-8"))
        for idx, feat in enumerate(data.get("features", [])):
            pt = extract_point(feat.get("geometry"))
            if not pt:
                continue
            lon, lat = pt
            props = feat.get("properties") or {}
            cat = None
            for k in ("amenity", "tourism", "shop", "leisure", "office", "building"):
                v = str(props.get(k) or "").strip().lower()
                if v in CATEGORY_MAP:
                    cat = CATEGORY_MAP[v]
                    break
            if not cat:
                continue
            name = str(props.get("name:th") or props.get("name") or "").strip()
            name_en = str(props.get("name:en") or "").strip()
            if not name:
                continue
            osm_id = props.get("osm_id") or f"poi{idx}"
            all_items.append((f"poi_{osm_id}", name, name_en, cat, lat, lon))

    print(f"[loaded] Total raw Thailand places+POIs: {len(all_items)}")
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    for reg_id, file_name, prefix, south, west, north, east in REGIONS:
        records: list[dict[str, Any]] = []
        seen: set[tuple[str, int, int]] = set()
        counts: Counter[str] = Counter()
        for raw_id, name, name_en, ptype, lat, lon in all_items:
            if not (south <= lat <= north and west <= lon <= east):
                continue
            key = (name.lower(), int(round(lat * 2000)), int(round(lon * 2000)))
            if key in seen:
                continue
            seen.add(key)
            records.append(
                {
                    "id": f"{prefix}{raw_id}",
                    "name": name,
                    "name_en": name_en,
                    "place_type": ptype,
                    "lat": round(lat, 6),
                    "lng": round(lon, 6),
                }
            )
            counts[ptype] += 1

        out_path = OUT_DIR / file_name
        raw = json.dumps(records, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        with gzip.open(out_path, "wb", compresslevel=9) as f:
            f.write(raw)
        size_mb = out_path.stat().st_size / (1024 * 1024)
        print(f"[done] {reg_id:12s} -> {file_name:26s} | {len(records):6d} pts | {size_mb:.2f} MB")


if __name__ == "__main__":
    main()
