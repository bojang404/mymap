#!/usr/bin/env python3
"""Extract nationwide Thailand justice agencies (courts, prosecutors, legal execution,
probation, prisons, correctional/juvenile centers) from cached HDX OSM POIs + curated KK."""

from __future__ import annotations

import json
import zipfile
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "hotosm_tha_points_of_interest_osm_geojson.zip"
OUTPUT_JSON = REPO_ROOT / "assets" / "map_packs" / "th_justice_agencies.json"

JUSTICE_AMENITIES = {"courthouse", "prison"}
JUSTICE_KEYWORDS = (
    "ศาลจังหวัด",
    "ศาลแขวง",
    "ศาลแพ่ง",
    "ศาลอาญา",
    "ศาลอุทธรณ์",
    "ศาลฎีกา",
    "ศาลปกครอง",
    "ศาลแรงงาน",
    "ศาลเยาวชน",
    "ศาลล้มละลาย",
    "ศาลภาษี",
    "ศาลทรัพย์สิน",
    "ศาลทหาร",
    "ศาลรัฐธรรมนูญ",
    "สำนักงานอัยการ",
    "อัยการจังหวัด",
    "อัยการภาค",
    "สำนักงานบังคับคดี",
    "สำนักงานคุมประพฤติ",
    "เรือนจำ",
    "ทัณฑสถาน",
    "สถานพินิจ",
    "สำนักงานยุติธรรมจังหวัด",
    "กรมบังคับคดี",
    "กรมคุมประพฤติ",
    "กรมราชทัณฑ์",
)
EXCLUDE_SUBSTRINGS = ("ศาลเจ้า", "ศาลพระภูมิ", "ศาลปู่", "ศาลตา", "ศาลหลักเมือง", "ศาลตายาย", "ศาลา")

# Import our curated Khon Kaen justice agencies so they are always included cleanly.
from merge_kk_justice_agencies import JUSTICE_AGENCIES as KK_CURATED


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
        return float(sum(p[0] for p in ring) / len(ring)), float(sum(p[1] for p in ring) / len(ring))
    if gtype == "MultiPolygon" and coords and coords[0] and coords[0][0]:
        ring = coords[0][0]
        return float(sum(p[0] for p in ring) / len(ring)), float(sum(p[1] for p in ring) / len(ring))
    return None


def main() -> None:
    out: list[dict[str, Any]] = []
    seen: set[str] = set()

    # 1) Seed curated Khon Kaen justice agencies first
    for item in KK_CURATED:
        rec = dict(item)
        rec["place_type"] = "justice"
        key = f"{rec['name'].lower()}|{round(rec['lat'], 2)}|{round(rec['lng'], 2)}"
        seen.add(key)
        out.append(rec)

    # 2) Extract all Thailand justice agencies from HDX OSM POIs
    with zipfile.ZipFile(CACHE_ZIP, "r") as zf:
        gnames = [n for n in zf.namelist() if n.lower().endswith(".geojson")]
        for gname in gnames:
            with zf.open(gname) as f:
                data = json.load(f)
            for idx, feat in enumerate(data.get("features", [])):
                pt = extract_point(feat.get("geometry"))
                if pt is None:
                    continue
                lon, lat = pt
                if not (5.5 <= lat <= 20.6 and 97.3 <= lon <= 105.7):
                    continue

                props = feat.get("properties") or {}
                amenity = str(props.get("amenity") or "").strip().lower()
                name_th = str(props.get("name:th") or props.get("name") or "").strip()
                name_en = str(props.get("name:en") or "").strip()
                if not name_th and name_en:
                    name_th = name_en
                if not name_th:
                    continue
                if any(bad in name_th for bad in EXCLUDE_SUBSTRINGS):
                    continue

                is_justice = (
                    amenity in JUSTICE_AMENITIES
                    or any(kw in name_th for kw in JUSTICE_KEYWORDS)
                    or "court" in name_en.lower()
                    or "prison" in name_en.lower()
                    or "prosecutor" in name_en.lower()
                )
                if not is_justice:
                    continue
                # Filter out sports courts (tennis/basketball/badminton/futsal court)
                low_en = name_en.lower()
                low_th = name_th.lower()
                if any(s in low_en or s in low_th for s in ("tennis", "badminton", "basketball", "futsal", "volleyball", "food court", "คอร์ท", "แบดมินตัน", "เทนนิส", "บาส")):
                    continue

                key = f"{name_th.lower()}|{round(lat, 2)}|{round(lon, 2)}"
                if key in seen:
                    continue
                seen.add(key)

                osm_id = str(props.get("osm_id") or idx)
                out.append({
                    "id": f"th_justice_{osm_id}",
                    "name": name_th,
                    "name_en": name_en,
                    "place_type": "justice",
                    "lat": round(lat, 6),
                    "lng": round(lon, 6),
                })

    out.sort(key=lambda x: (x["name"], x["id"]))
    OUTPUT_JSON.write_text(
        json.dumps(out, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"[done] Wrote {OUTPUT_JSON} ({len(out)} nationwide Thailand justice agencies, {OUTPUT_JSON.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    main()
