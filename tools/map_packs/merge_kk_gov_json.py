#!/usr/bin/env python3
"""Extract Groups 1-4 from Khon Kaen government facility JSON (kk.json)
and merge cleanly (with deduplication) into khonkaen_pois.json & khonkaen_places.json."""

from __future__ import annotations

import json
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

SRC_DEFAULT = Path(r"c:\Users\LENOVO\Desktop\kk.json")
REPO_ROOT = Path(__file__).resolve().parents[2]
POIS_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"
PLACES_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json"

MIN_LAT, MAX_LAT = 15.40, 17.30
MIN_LON, MAX_LON = 101.50, 103.50


def clean_text(v: Any) -> str:
    return str(v or "").replace("\u200b", "").replace("\ufeff", "").strip()


def parse_coord(v: Any) -> float | None:
    s = clean_text(v)
    if not s:
        return None
    try:
        f = float(s)
        return f if f == f else None
    except ValueError:
        return None


def classify_named(gid: str, name: str) -> str:
    if "โรงพยาบาล" in name or "รพ.สต." in name or "อนามัย" in name:
        return "hospital"
    if gid == "1":
        return "government"
    if gid == "2":
        return "school"
    if gid == "3":
        return "temple"
    return "government"


def main() -> None:
    src_path = Path(sys.argv[1]) if len(sys.argv) > 1 else SRC_DEFAULT
    raw = json.loads(src_path.read_text(encoding="utf-8"))

    # 1) Load existing POIs (excluding any prior kkgov_ entries for idempotency)
    existing_pois = [
        p for p in json.loads(POIS_JSON.read_text(encoding="utf-8"))
        if not str(p.get("id", "")).startswith("kkgov_")
    ]
    seen_pois: set[str] = {
        f"{p['place_type']}|{clean_text(p['name']).lower()}|{round(float(p['lat']), 3)}|{round(float(p['lng']), 3)}"
        for p in existing_pois
    }

    # 2) Load existing places (excluding any prior kkgov_moo_ entries)
    existing_places = [
        p for p in json.loads(PLACES_JSON.read_text(encoding="utf-8"))
        if not str(p.get("id", "")).startswith("kkgov_moo_")
    ]
    existing_moo_keys: set[str] = set()
    for p in existing_places:
        if str(p.get("id", "")).startswith("kk8_moo_"):
            existing_moo_keys.add(clean_text(p.get("name", "")).lower())

    added_pois: list[dict[str, Any]] = []
    poi_counts: Counter[str] = Counter()
    skipped_bad_coords = 0

    # Group unnamed Group-4 records by unique (aname, tname, mcode, mname) for village centroids
    village_buckets: dict[tuple[str, str, str, str], list[tuple[float, float]]] = defaultdict(list)

    for idx, row in enumerate(raw):
        lat = parse_coord(row.get("oct_side01_lat"))
        lon = parse_coord(row.get("oct_side01_lon"))
        if lat is None or lon is None or not (MIN_LAT <= lat <= MAX_LAT and MIN_LON <= lon <= MAX_LON):
            skipped_bad_coords += 1
            continue

        gid = clean_text(row.get("gov_office_id"))
        name = clean_text(row.get("oct_side01_name"))
        aname = clean_text(row.get("aname"))
        tname = clean_text(row.get("tname"))
        mname = clean_text(row.get("mname"))
        mcode = clean_text(row.get("mcode"))

        if name:
            cat = classify_named(gid, name)
            dedup_key = f"{cat}|{name.lower()}|{round(lat, 3)}|{round(lon, 3)}"
            if dedup_key in seen_pois:
                continue
            seen_pois.add(dedup_key)
            ctx = " ".join(part for part in (f"ต.{tname}" if tname else "", f"อ.{aname}" if aname else "") if part)
            added_pois.append({
                "id": f"kkgov_{gid}_{idx}",
                "name": name,
                "name_en": ctx,
                "place_type": cat,
                "lat": round(lat, 6),
                "lng": round(lon, 6),
            })
            poi_counts[cat] += 1
        elif gid == "4" and mname and aname:
            village_buckets[(aname, tname, mcode, mname)].append((lat, lon))

    # Build deduplicated villages/communities from unnamed Group 4 (covers all 26 districts!)
    # DOPA village codes are 8 digits (tcode 6 + moo 2).  9-digit mcode values in
    # municipal areas identify communities (ชุมชน), not หมู่ที่; never take their
    # last two digits as a village number.
    added_villages: list[dict[str, Any]] = []
    for (aname, tname, mcode, mname), pts in sorted(village_buckets.items()):
        is_community = len(mcode) >= 9
        if is_community:
            community_name = mname if mname.startswith("ชุมชน") else f"ชุมชน{mname}"
            label = community_name + (f" ต.{tname}" if tname else "") + f" อ.{aname}"
            name_en = " ".join(part for part in (community_name, tname, aname) if part)
            place_type = "village"
        else:
            moo_num = ""
            if len(mcode) == 8 and mcode[-2:].isdigit():
                val = int(mcode[-2:])
                if 1 <= val <= 99:
                    moo_num = str(val)
            label = f"บ้าน{mname}" + (f" ม.{moo_num}" if moo_num else "") + (f" ต.{tname}" if tname else "") + f" อ.{aname}"
            name_en = f"หมู่ {moo_num} {mname} {tname} {aname}".strip()
            place_type = "moo_village"
        if label.lower() in existing_moo_keys:
            continue
        existing_moo_keys.add(label.lower())

        avg_lat = sum(p[0] for p in pts) / len(pts)
        avg_lon = sum(p[1] for p in pts) / len(pts)
        added_villages.append({
            "id": f"kkgov_moo_{mcode or len(added_villages)}",
            "name": label,
            "name_en": name_en,
            "place_type": place_type,
            "lat": round(avg_lat, 6),
            "lng": round(avg_lon, 6),
        })

    final_pois = existing_pois + added_pois
    final_pois.sort(key=lambda x: (x["place_type"], x["name"], x["id"]))
    POIS_JSON.write_text(json.dumps(final_pois, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    final_places = existing_places + added_villages
    PLACES_JSON.write_text(json.dumps(final_places, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    print(f"[done] Added {len(added_pois)} named POIs from kk.json: {dict(poi_counts)}")
    print(f"[done] Added {len(added_villages)} unique 26-district moo villages from Group 4 (skipped invalid coords: {skipped_bad_coords})")
    print(f"[totals] POIs: {len(final_pois)} ({POIS_JSON.stat().st_size / 1024:.1f} KB) | Places: {len(final_places)} ({PLACES_JSON.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    main()
