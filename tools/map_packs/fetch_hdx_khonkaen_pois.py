#!/usr/bin/env python3
"""Download HDX HOTOSM Thailand Points of Interest GeoJSON and filter to Khon Kaen."""

from __future__ import annotations

import json
import shutil
import urllib.request
import zipfile
from collections import Counter
from pathlib import Path
from typing import Any

HDX_POIS_GEOJSON_ZIP_URL = (
    "https://production-raw-data-api.s3.amazonaws.com/ISO3/THA/points_of_interest/"
    "hotosm_tha_points_of_interest_osm_geojson.zip"
)

# Khon Kaen province bounding box
MIN_LON, MIN_LAT, MAX_LON, MAX_LAT = 101.70, 15.55, 103.20, 17.15

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "hotosm_tha_points_of_interest_osm_geojson.zip"
OUTPUT_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"

CATEGORY_MAP = {
    # Government & public services
    "townhall": "government",
    "government": "government",
    "police": "government",
    "fire_station": "government",
    "post_office": "government",
    "courthouse": "government",
    "public_building": "government",
    "community_centre": "government",
    # Temples & places of worship
    "place_of_worship": "temple",
    "monastery": "temple",
    # Schools & education
    "school": "school",
    "college": "school",
    "university": "school",
    "kindergarten": "school",
    # Gas stations
    "fuel": "fuel",
    # Hospitals & clinics
    "hospital": "hospital",
    "clinic": "hospital",
    "doctors": "hospital",
    "pharmacy": "hospital",
    "health_post": "hospital",
    # Markets, malls, convenience stores, banks, ATMs, transport hubs
    "marketplace": "market",
    "supermarket": "market",
    "mall": "market",
    "department_store": "market",
    "convenience": "market",
    "bank": "market",
    "atm": "market",
    "bus_station": "market",
    "station": "market",
    # Cafes & coffee shops
    "cafe": "cafe",
    "coffee_shop": "cafe",
}


def download_if_missing(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"[cache] Using {dest} ({dest.stat().st_size / (1024 * 1024):.2f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".zip.part")
    print(f"[download] Fetching {url} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "osm-pinmap/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp, tmp.open("wb") as out:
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
        return float(sum(pt[0] for pt in ring) / len(ring)), float(sum(pt[1] for pt in ring) / len(ring))
    if gtype == "MultiPolygon" and coords and coords[0] and coords[0][0]:
        ring = coords[0][0]
        return float(sum(pt[0] for pt in ring) / len(ring)), float(sum(pt[1] for pt in ring) / len(ring))
    return None


def classify(props: dict[str, Any], name_th: str) -> str | None:
    for key in ("amenity", "shop", "office", "public_transport", "railway", "tourism"):
        val = str(props.get(key) or "").strip().lower()
        if val in CATEGORY_MAP:
            return CATEGORY_MAP[val]
    # Thai name heuristics for untagged/generic POIs
    if name_th.startswith("วัด") or name_th.startswith("สำนักสงฆ์"):
        return "temple"
    if name_th.startswith("โรงเรียน") or name_th.startswith("ร.ร.") or name_th.startswith("วิทยาลัย"):
        return "school"
    if "ปั๊ม" in name_th or "ปตท." in name_th or "บางจาก" in name_th or "พีที" in name_th:
        return "fuel"
    if name_th.startswith("โรงพยาบาล") or name_th.startswith("รพ.สต.") or "อนามัย" in name_th:
        return "hospital"
    if (
        name_th.startswith("อบต.")
        or name_th.startswith("เทศบาล")
        or name_th.startswith("ที่ว่าการอำเภอ")
        or name_th.startswith("สถานีตำรวจ")
        or name_th.startswith("สภ.")
        or "สำนักงานขนส่ง" in name_th
        or "ขนส่งจังหวัด" in name_th
        or "สำนักงานที่ดิน" in name_th
        or "การไฟฟ้า" in name_th
        or "กฟภ" in name_th
        or "การประปา" in name_th
        or "กปภ" in name_th
        or "ไปรษณีย์" in name_th
        or name_th.startswith("ศาล")
        or "สำนักงานเกษตร" in name_th
        or "สรรพากร" in name_th
        or "ประกันสังคม" in name_th
    ):
        return "government"
    low = name_th.lower()
    if (
        "cafe" in low
        or "café" in low
        or "coffee" in low
        or "คาเฟ่" in name_th
        or "กาแฟ" in name_th
        or "อเมซอน" in name_th
        or "amazon" in low
        or "พันธุ์ไทย" in name_th
        or "punthai" in low
        or "อินทนิล" in name_th
        or "inthanin" in low
    ):
        return "cafe"
    if (
        "7-eleven" in low
        or "เซเว่น" in name_th
        or "โลตัส" in name_th
        or "lotus" in low
        or "cj " in low
        or "ซีเจ" in name_th
        or "mini big c" in low
        or "บิ๊กซี" in name_th
        or "big c" in low
        or "แม็คโคร" in name_th
        or "makro" in low
        or "เซ็นทรัล" in name_th
        or "central" in low
        or "โรบินสัน" in name_th
        or "โกลบอลเฮ้าส์" in name_th
        or "ไทวัสดุ" in name_th
        or "ดูโฮม" in name_th
        or "atm" in low
        or "เอทีเอ็ม" in name_th
    ):
        return "market"
    return None


def main() -> None:
    download_if_missing(HDX_POIS_GEOJSON_ZIP_URL, CACHE_ZIP)

    pois: list[dict[str, Any]] = []
    seen_keys: set[str] = set()
    counts: Counter[str] = Counter()

    with zipfile.ZipFile(CACHE_ZIP, "r") as zf:
        geojson_names = [n for n in zf.namelist() if n.lower().endswith(".geojson")]
        if not geojson_names:
            raise SystemExit("No .geojson found inside HDX POIs zip archive.")
        for gname in geojson_names:
            print(f"[parse] Reading {gname} ...")
            with zf.open(gname) as f:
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

                category = classify(props, name_th)
                if category is None:
                    continue

                dedup_key = f"{category}|{name_th.lower()}|{round(lat, 3)}|{round(lon, 3)}"
                if dedup_key in seen_keys:
                    continue
                seen_keys.add(dedup_key)

                osm_id = str(props.get("osm_id") or f"{category}_{idx}")
                pois.append({
                    "id": f"poi_{osm_id}",
                    "name": name_th,
                    "name_en": name_en,
                    "place_type": category,
                    "lat": round(lat, 6),
                    "lng": round(lon, 6),
                })
                counts[category] += 1

    pois.sort(key=lambda x: (x["place_type"], x["name"], x["id"]))
    OUTPUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT_JSON.write_text(
        json.dumps(pois, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"[done] Wrote {OUTPUT_JSON} ({len(pois)} Khon Kaen POIs, {OUTPUT_JSON.stat().st_size / 1024:.1f} KB)")
    print("[counts]", dict(counts))


if __name__ == "__main__":
    main()
