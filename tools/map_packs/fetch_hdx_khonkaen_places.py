#!/usr/bin/env python3
"""Download HDX HOTOSM Thailand Populated Places GeoJSON and filter to Khon Kaen."""

from __future__ import annotations

import json
import shutil
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

HDX_GEOJSON_ZIP_URL = (
    "https://production-raw-data-api.s3.amazonaws.com/ISO3/THA/populated_places/"
    "hotosm_tha_populated_places_osm_geojson.zip"
)

# Khon Kaen province bounding box (matches kk_province in pack_catalog.json)
MIN_LON, MIN_LAT, MAX_LON, MAX_LAT = 101.70, 15.55, 103.20, 17.15

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "hotosm_tha_populated_places_osm_geojson.zip"
OUTPUT_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json"


def download_if_missing(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"[cache] Using {dest} ({dest.stat().st_size / (1024 * 1024):.2f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".zip.part")
    print(f"[download] Fetching {url} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "osm-pinmap/1.0"})
    with urllib.request.urlopen(req, timeout=60) as resp, tmp.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 1024)
    tmp.replace(dest)
    print(f"[download] Saved {dest} ({dest.stat().st_size / (1024 * 1024):.2f} MB)")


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
        lon = sum(pt[0] for pt in ring) / len(ring)
        lat = sum(pt[1] for pt in ring) / len(ring)
        return float(lon), float(lat)
    if gtype == "MultiPolygon" and coords and coords[0] and coords[0][0]:
        ring = coords[0][0]
        lon = sum(pt[0] for pt in ring) / len(ring)
        lat = sum(pt[1] for pt in ring) / len(ring)
        return float(lon), float(lat)
    return None


def main() -> None:
    download_if_missing(HDX_GEOJSON_ZIP_URL, CACHE_ZIP)

    places: list[dict[str, Any]] = []
    seen_keys: set[str] = set()

    with zipfile.ZipFile(CACHE_ZIP, "r") as zf:
        geojson_names = [n for n in zf.namelist() if n.lower().endswith(".geojson")]
        if not geojson_names:
            raise SystemExit("No .geojson found inside HDX zip archive.")
        print(f"[parse] Reading {geojson_names[0]} ...")
        with zf.open(geojson_names[0]) as f:
            data = json.load(f)

    for idx, feat in enumerate(data.get("features", [])):
        pt = extract_point(feat.get("geometry"))
        if pt is None:
            continue
        lon, lat = pt
        if not (MIN_LON <= lon <= MAX_LON and MIN_LAT <= lat <= MAX_LAT):
            continue

        props = feat.get("properties") or {}
        name_th = str(props.get("name:th") or props.get("name") or "").strip()
        name_en = str(props.get("name:en") or "").strip()
        if not name_th and name_en:
            name_th = name_en
        if not name_th:
            continue

        place_type = str(props.get("place") or "village").strip().lower()
        osm_id = str(props.get("osm_id") or f"hdx_{idx}")
        dedup_key = f"{name_th.lower()}|{round(lat, 3)}|{round(lon, 3)}"
        if dedup_key in seen_keys:
            continue
        seen_keys.add(dedup_key)

        places.append({
            "id": f"hdx_{osm_id}",
            "name": name_th,
            "name_en": name_en,
            "place_type": place_type,
            "lat": round(lat, 6),
            "lng": round(lon, 6),
        })

    places.sort(key=lambda x: (x["name"], x["id"]))
    OUTPUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT_JSON.write_text(
        json.dumps(places, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"[done] Wrote {OUTPUT_JSON} ({len(places)} Khon Kaen places, {OUTPUT_JSON.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    main()
