#!/usr/bin/env python3
"""Fetch latest Khon Kaen shopping malls, superstores, and convenience stores
from OpenStreetMap Overpass API and merge (deduplicated) into
`assets/map_packs/khonkaen_pois.json`.
"""

from __future__ import annotations

import json
import math
import urllib.parse
import urllib.request
from collections import Counter
from pathlib import Path
from typing import Any

# Khon Kaen province bounding box (all 26 districts)
SOUTH, WEST, NORTH, EAST = 15.55, 101.70, 17.15, 103.20

REPO_ROOT = Path(__file__).resolve().parents[2]
POIS_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"
CACHE_JSON = REPO_ROOT / "tools" / "map_packs" / ".cache" / "kk_malls_conv_overpass.json"

OVERPASS_URLS = [
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass-api.de/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]

# Guaranteed major Khon Kaen malls & home-improvement superstores (only inserted if
# no existing record with a matching keyword is within 350m).
CURATED_KK_MALLS: list[dict[str, Any]] = [
    {
        "id": "curated_kk_tukcom",
        "name": "ตึกคอม ขอนแก่น",
        "name_en": "Tukcom Khon Kaen",
        "place_type": "market",
        "lat": 16.43269,
        "lng": 102.82665,
    },
    {
        "id": "curated_kk_central",
        "name": "เซ็นทรัล ขอนแก่น",
        "name_en": "Central Khon Kaen",
        "place_type": "market",
        "lat": 16.43209,
        "lng": 102.82568,
    },
    {
        "id": "curated_kk_fairy",
        "name": "แฟรี่พลาซ่า ขอนแก่น",
        "name_en": "Fairy Plaza Khon Kaen",
        "place_type": "market",
        "lat": 16.43356,
        "lng": 102.83585,
    },
    {
        "id": "curated_kk_tontann",
        "name": "ตลาดต้นตาล ขอนแก่น",
        "name_en": "Ton Tann Market Khon Kaen",
        "place_type": "market",
        "lat": 16.41840,
        "lng": 102.82560,
    },
    {
        "id": "curated_kk_oufou",
        "name": "ตลาดอู้ฟู่ ขอนแก่น",
        "name_en": "Oufou Market Khon Kaen",
        "place_type": "market",
        "lat": 16.40488,
        "lng": 102.82068,
    },
    {
        "id": "curated_kk_homepro",
        "name": "โฮมโปร ขอนแก่น",
        "name_en": "HomePro Khon Kaen",
        "place_type": "market",
        "lat": 16.40850,
        "lng": 102.82210,
    },
    {
        "id": "curated_kk_dohome",
        "name": "ดูโฮม ขอนแก่น",
        "name_en": "DoHome Khon Kaen",
        "place_type": "market",
        "lat": 16.36450,
        "lng": 102.80580,
    },
    {
        "id": "curated_kk_thaiwatsadu",
        "name": "ไทวัสดุ ขอนแก่น",
        "name_en": "Thai Watsadu Khon Kaen",
        "place_type": "market",
        "lat": 16.40330,
        "lng": 102.82030,
    },
    {
        "id": "curated_kk_globalhouse",
        "name": "โกลบอลเฮ้าส์ ขอนแก่น",
        "name_en": "Global House Khon Kaen",
        "place_type": "market",
        "lat": 16.45360,
        "lng": 102.85290,
    },
    {
        "id": "curated_kk_boonthavorn",
        "name": "บุญถาวร ขอนแก่น",
        "name_en": "Boonthavorn Khon Kaen",
        "place_type": "market",
        "lat": 16.37880,
        "lng": 102.81170,
    },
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


def fetch_overpass() -> dict[str, Any]:
    if CACHE_JSON.exists() and CACHE_JSON.stat().st_size > 2000:
        print(f"[cache] Using {CACHE_JSON} ({CACHE_JSON.stat().st_size / 1024:.1f} KB)")
        return json.loads(CACHE_JSON.read_text(encoding="utf-8"))

    query = f"""
    [out:json][timeout:60];
    (
      nwr["shop"~"^(convenience|supermarket|mall|department_store|wholesale|doityourself|hardware|general|variety_store)$"]({SOUTH},{WEST},{NORTH},{EAST});
      nwr["amenity"="marketplace"]({SOUTH},{WEST},{NORTH},{EAST});
    );
    out center tags;
    """
    body = urllib.parse.urlencode({"data": query}).encode("utf-8")
    last_err: Exception | None = None
    for url in OVERPASS_URLS:
        print(f"[overpass] Querying {url} ...")
        req = urllib.request.Request(
            url,
            data=body,
            headers={"User-Agent": "MyMapPoiUpdater/1.0", "Content-Type": "application/x-www-form-urlencoded"},
        )
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                raw = resp.read()
            if len(raw) < 1000:
                raise RuntimeError(f"Tiny response ({len(raw)} bytes)")
            parsed = json.loads(raw.decode("utf-8"))
            if not isinstance(parsed.get("elements"), list) or len(parsed["elements"]) == 0:
                raise RuntimeError("Empty elements list")
            CACHE_JSON.parent.mkdir(parents=True, exist_ok=True)
            CACHE_JSON.write_bytes(raw)
            print(f"[overpass] Saved {len(parsed['elements'])} elements -> {CACHE_JSON}")
            return parsed
        except Exception as exc:
            print(f"[overpass] Failed on {url}: {exc}")
            last_err = exc
    raise RuntimeError(f"All Overpass mirrors failed: {last_err}")


def norm_name(s: str) -> str:
    return "".join(s.lower().split())


def main() -> None:
    existing: list[dict[str, Any]] = json.loads(POIS_JSON.read_text(encoding="utf-8"))
    print(f"[load] Existing khonkaen_pois.json: {len(existing)} records")

    # Spatial index for market/convenience deduplication (~150m buckets)
    existing_markets = [x for x in existing if x.get("place_type") == "market"]
    existing_ids = {x["id"] for x in existing}

    def is_duplicate(name: str, lat: float, lng: float, radius_m: float = 120.0) -> bool:
        nn = norm_name(name)
        for m in existing_markets:
            if abs(m["lat"] - lat) > 0.004 or abs(m["lng"] - lng) > 0.004:
                continue
            d = haversine_m(m["lat"], m["lng"], lat, lng)
            if d <= radius_m:
                mn = norm_name(m["name"])
                # Same brand/name nearby, or very close (<45m) same-type point
                if nn == mn or nn in mn or mn in nn or d <= 45.0:
                    return True
        return False

    overpass = fetch_overpass()
    added = 0
    brand_counts: Counter[str] = Counter()

    for el in overpass.get("elements", []):
        tags = el.get("tags") or {}
        lat = el.get("lat") if "lat" in el else (el.get("center") or {}).get("lat")
        lng = el.get("lon") if "lon" in el else (el.get("center") or {}).get("lon")
        if lat is None or lng is None:
            continue
        lat = float(lat)
        lng = float(lng)
        if not (SOUTH <= lat <= NORTH and WEST <= lng <= EAST):
            continue

        # Skip ATMs/banks that matched brand regex if they are not actual stores
        if tags.get("amenity") in ("atm", "bank") and "shop" not in tags:
            continue

        name = str(
            tags.get("name:th")
            or tags.get("name")
            or tags.get("brand:th")
            or tags.get("brand")
            or ""
        ).strip()
        name_en = str(tags.get("name:en") or tags.get("brand:en") or "").strip()
        if not name:
            continue

        branch = str(tags.get("branch:th") or tags.get("branch") or "").strip()
        if branch and branch.lower() not in name.lower():
            name = f"{name} ({branch})"

        rid = f"osm_mkt_{el.get('type', 'n')}_{el.get('id')}"
        if rid in existing_ids or is_duplicate(name, lat, lng, radius_m=120.0):
            continue

        rec = {
            "id": rid,
            "name": name,
            "name_en": name_en,
            "place_type": "market",
            "lat": round(lat, 6),
            "lng": round(lng, 6),
        }
        existing.append(rec)
        existing_markets.append(rec)
        existing_ids.add(rid)
        added += 1

        low = (name + " " + name_en).lower()
        for label, kws in [
            ("7-Eleven", ["7-eleven", "7-11", "เซเว่น"]),
            ("CJ More", ["cj ", "cj more", "ซีเจ", "cj supermarket"]),
            ("Lotus", ["lotus", "โลตัส"]),
            ("Big C", ["big c", "บิ๊กซี"]),
            ("Makro", ["makro", "แม็คโคร"]),
            ("DIY/Home", ["dohome", "ดูโฮม", "homepro", "โฮมโปร", "ไทวัสดุ", "thai watsadu", "global house", "โกลบอล", "boonthavorn", "บุญถาวร"]),
            ("Mall", ["central", "เซ็นทรัล", "fairy", "แฟรี่", "tukcom", "ตึกคอม"]),
        ]:
            if any(w in low for w in kws):
                brand_counts[label] += 1
                break
        else:
            brand_counts["Other shop/market"] += 1

    # Add curated guaranteed major Khon Kaen malls/superstores if not already present within 350m
    curated_added = 0
    for c in CURATED_KK_MALLS:
        if c["id"] in existing_ids:
            continue
        if is_duplicate(c["name"], c["lat"], c["lng"], radius_m=350.0):
            continue
        if c.get("name_en") and is_duplicate(c["name_en"], c["lat"], c["lng"], radius_m=350.0):
            continue
        existing.append(c)
        existing_markets.append(c)
        existing_ids.add(c["id"])
        curated_added += 1

    POIS_JSON.write_text(json.dumps(existing, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"[done] Added {added} Overpass + {curated_added} curated malls/stores -> total POIs: {len(existing)}")
    print("[added breakdown]", dict(brand_counts.most_common()))


if __name__ == "__main__":
    main()
