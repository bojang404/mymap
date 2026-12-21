#!/usr/bin/env python3
"""Extract Khon Kaen restaurants, fast food, and food courts from cached HDX
HOTOSM GeoJSON + live OSM Overpass API, deduplicate, and merge into
`assets/map_packs/khonkaen_pois.json` under `place_type: "restaurant"`.
"""

from __future__ import annotations

import json
import math
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

SOUTH, WEST, NORTH, EAST = 15.55, 101.70, 17.15, 103.20

REPO_ROOT = Path(__file__).resolve().parents[2]
POIS_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"
HDX_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "hotosm_tha_points_of_interest_osm_geojson.zip"
CACHE_OVERPASS = REPO_ROOT / "tools" / "map_packs" / ".cache" / "kk_restaurants_overpass.json"

OVERPASS_URLS = [
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass-api.de/api/interpreter",
]


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (
        math.sin(dlat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def norm(s: str) -> str:
    return "".join(s.lower().split())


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


def fetch_overpass() -> list[dict[str, Any]]:
    if CACHE_OVERPASS.exists() and CACHE_OVERPASS.stat().st_size > 1000:
        return json.loads(CACHE_OVERPASS.read_text(encoding="utf-8")).get("elements", [])

    query = f"""
    [out:json][timeout:45];
    nwr["amenity"~"^(restaurant|fast_food|food_court)$"]({SOUTH},{WEST},{NORTH},{EAST});
    out center tags;
    """
    body = urllib.parse.urlencode({"data": query}).encode("utf-8")
    for url in OVERPASS_URLS:
        try:
            print(f"[overpass] Querying {url} ...")
            req = urllib.request.Request(
                url,
                data=body,
                headers={"User-Agent": "MyMapPoiUpdater/1.0", "Content-Type": "application/x-www-form-urlencoded"},
            )
            with urllib.request.urlopen(req, timeout=45) as resp:
                raw = resp.read()
            parsed = json.loads(raw.decode("utf-8"))
            els = parsed.get("elements") or []
            if els:
                CACHE_OVERPASS.parent.mkdir(parents=True, exist_ok=True)
                CACHE_OVERPASS.write_bytes(raw)
                print(f"[overpass] Fetched {len(els)} restaurant elements")
                return els
        except Exception as exc:
            print(f"[overpass] Skipped {url}: {exc}")
    return []


def main() -> None:
    existing: list[dict[str, Any]] = json.loads(POIS_JSON.read_text(encoding="utf-8"))
    existing_ids = {x["id"] for x in existing}
    rest_list = [x for x in existing if x.get("place_type") == "restaurant"]

    def add_if_new(rid: str, name: str, name_en: str, lat: float, lng: float) -> bool:
        if rid in existing_ids or not name:
            return False
        nn = norm(name)
        for r in rest_list:
            if abs(r["lat"] - lat) > 0.002 or abs(r["lng"] - lng) > 0.002:
                continue
            d = haversine_m(r["lat"], r["lng"], lat, lng)
            if d <= 80.0 and (nn == norm(r["name"]) or d <= 30.0):
                return False
        rec = {
            "id": rid,
            "name": name,
            "name_en": name_en,
            "place_type": "restaurant",
            "lat": round(lat, 6),
            "lng": round(lng, 6),
        }
        existing.append(rec)
        rest_list.append(rec)
        existing_ids.add(rid)
        return True

    added_hdx = 0
    if HDX_ZIP.exists():
        with zipfile.ZipFile(HDX_ZIP, "r") as zf:
            gname = next(n for n in zf.namelist() if n.endswith(".geojson"))
            data = json.loads(zf.read(gname).decode("utf-8"))
            for idx, feat in enumerate(data.get("features", [])):
                pt = extract_point(feat.get("geometry"))
                if not pt:
                    continue
                lon, lat = pt
                if not (WEST <= lon <= EAST and SOUTH <= lat <= NORTH):
                    continue
                props = feat.get("properties") or {}
                am = str(props.get("amenity") or "").strip().lower()
                if am not in ("restaurant", "fast_food", "food_court"):
                    continue
                name = str(props.get("name:th") or props.get("name") or "").strip()
                name_en = str(props.get("name:en") or "").strip()
                osm_id = props.get("osm_id") or f"hdx{idx}"
                if add_if_new(f"kk_rest_{osm_id}", name, name_en, lat, lon):
                    added_hdx += 1

    added_ov = 0
    for el in fetch_overpass():
        tags = el.get("tags") or {}
        lat = el.get("lat") if "lat" in el else (el.get("center") or {}).get("lat")
        lng = el.get("lon") if "lon" in el else (el.get("center") or {}).get("lon")
        if lat is None or lng is None:
            continue
        lat, lng = float(lat), float(lng)
        if not (SOUTH <= lat <= NORTH and WEST <= lng <= EAST):
            continue
        name = str(tags.get("name:th") or tags.get("name") or tags.get("brand:th") or tags.get("brand") or "").strip()
        name_en = str(tags.get("name:en") or tags.get("brand:en") or "").strip()
        rid = f"osm_rest_{el.get('type', 'n')}_{el.get('id')}"
        if add_if_new(rid, name, name_en, lat, lng):
            added_ov += 1

    POIS_JSON.write_text(json.dumps(existing, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"[done] Added {added_hdx} HDX + {added_ov} Overpass restaurants (total restaurants={len(rest_list)}, total POIs={len(existing)})")


if __name__ == "__main__":
    main()
