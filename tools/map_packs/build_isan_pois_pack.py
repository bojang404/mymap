#!/usr/bin/env python3
"""Build downloadable Northeast Thailand (Isan) offline villages & POIs pack.

Reads cached HDX HOTOSM Thailand Populated Places + Points of Interest GeoJSON zips,
filters to Northeast Thailand (Isan: 14.10..18.50, 100.80..105.70), deduplicates,
and writes `build_map_packs/th_northeast_pois.json.gz`.
"""

from __future__ import annotations

import gzip
import json
import zipfile
from collections import Counter
from pathlib import Path
from typing import Any

MIN_LON, MIN_LAT, MAX_LON, MAX_LAT = 100.80, 14.10, 105.70, 18.50

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = REPO_ROOT / "tools" / "map_packs" / ".cache"
PLACES_ZIP = CACHE_DIR / "hotosm_tha_populated_places_osm_geojson.zip"
POIS_ZIP = CACHE_DIR / "hotosm_tha_points_of_interest_osm_geojson.zip"
OUTPUT_GZ = REPO_ROOT / "build_map_packs" / "th_northeast_pois.json.gz"

CATEGORY_MAP = {
    "townhall": "government",
    "government": "government",
    "police": "government",
    "fire_station": "government",
    "post_office": "government",
    "courthouse": "justice",
    "prison": "justice",
    "public_building": "government",
    "community_centre": "government",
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
    "cafe": "cafe",
    "coffee_shop": "cafe",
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
        return (
            sum(p[0] for p in ring) / len(ring),
            sum(p[1] for p in ring) / len(ring),
        )
    if gtype == "MultiPolygon" and coords and coords[0] and coords[0][0]:
        ring = coords[0][0]
        return (
            sum(p[0] for p in ring) / len(ring),
            sum(p[1] for p in ring) / len(ring),
        )
    return None


def main() -> None:
    records: list[dict[str, Any]] = []
    seen: set[tuple[str, int, int]] = set()
    counts: Counter[str] = Counter()

    def add_record(rid: str, name: str, name_en: str, ptype: str, lat: float, lng: float) -> None:
        key = (name.lower(), int(round(lat * 2000)), int(round(lng * 2000)))
        if key in seen:
            return
        seen.add(key)
        records.append(
            {
                "id": rid,
                "name": name,
                "name_en": name_en,
                "place_type": ptype,
                "lat": round(lat, 6),
                "lng": round(lng, 6),
            }
        )
        counts[ptype] += 1

    # 1. Populated places (villages, towns, cities)
    with zipfile.ZipFile(PLACES_ZIP, "r") as zf:
        gname = next(n for n in zf.namelist() if n.endswith(".geojson"))
        data = json.loads(zf.read(gname).decode("utf-8"))
        for idx, feat in enumerate(data.get("features", [])):
            pt = extract_point(feat.get("geometry"))
            if not pt:
                continue
            lon, lat = pt
            if not (MIN_LON <= lon <= MAX_LON and MIN_LAT <= lat <= MAX_LAT):
                continue
            props = feat.get("properties") or {}
            name = str(props.get("name:th") or props.get("name") or "").strip()
            name_en = str(props.get("name:en") or "").strip()
            if not name:
                continue
            ptype = str(props.get("place") or "village").strip().lower()
            if ptype not in ("city", "town", "village", "hamlet", "suburb", "neighbourhood"):
                ptype = "village"
            osm_id = props.get("osm_id") or f"p{idx}"
            add_record(f"isan_pl_{osm_id}", name, name_en, ptype, lat, lon)

    # 2. POIs (temples, schools, fuel, hospitals, markets, cafes, govt, justice)
    with zipfile.ZipFile(POIS_ZIP, "r") as zf:
        gname = next(n for n in zf.namelist() if n.endswith(".geojson"))
        data = json.loads(zf.read(gname).decode("utf-8"))
        for idx, feat in enumerate(data.get("features", [])):
            pt = extract_point(feat.get("geometry"))
            if not pt:
                continue
            lon, lat = pt
            if not (MIN_LON <= lon <= MAX_LON and MIN_LAT <= lat <= MAX_LAT):
                continue
            props = feat.get("properties") or {}
            raw_cat = str(
                props.get("amenity")
                or props.get("shop")
                or props.get("tourism")
                or props.get("office")
                or props.get("building")
                or ""
            ).strip().lower()
            cat = CATEGORY_MAP.get(raw_cat)
            if not cat:
                continue
            name = str(props.get("name:th") or props.get("name") or "").strip()
            name_en = str(props.get("name:en") or "").strip()
            if not name:
                continue
            osm_id = props.get("osm_id") or f"poi{idx}"
            add_record(f"isan_poi_{osm_id}", name, name_en, cat, lat, lon)

    OUTPUT_GZ.parent.mkdir(parents=True, exist_ok=True)
    raw = json.dumps(records, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    with gzip.open(OUTPUT_GZ, "wb", compresslevel=9) as f:
        f.write(raw)

    size_mb = OUTPUT_GZ.stat().st_size / (1024 * 1024)
    print(f"[done] Wrote {len(records)} Isan places/POIs -> {OUTPUT_GZ} ({size_mb:.2f} MB)")
    print("[breakdown]", dict(counts.most_common()))


if __name__ == "__main__":
    main()
