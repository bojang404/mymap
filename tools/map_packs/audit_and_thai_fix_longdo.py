#!/usr/bin/env python3
"""Audit Khon Kaen landmarks against Longdo Map API:
1. Remove bogus institution-prefixed entries (`บ้านสถานีตำรวจ...`, `บ้านศาลจังหวัด...`, etc.)
   from `khonkaen_places.json` while strictly preserving real villages (`บ้านศาลา`, etc.).
2. Convert English-only place/POI names to Thai (via brand dictionary + Longdo Map API),
   preserving the original English name in `name_en` for search.
3. Verify & snap drifted coordinates of English-only items and key 8-district
   government/police/hospital/court POIs against Longdo Map.
"""

from __future__ import annotations

import json
import math
import re
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
PLACES_PATH = REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json"
POIS_PATH = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"

LONGDO_KEY = "dc97cc7d9595520bb193ae8acdad2db5"
LONGDO_SEARCH_URL = "https://search.longdo.com/mapsearch/json/search"

THAI_RE = re.compile(r"[\u0E00-\u0E7F]")
LATIN_RE = re.compile(r"[A-Za-z]")

# Bogus institution names accidentally prefixed with "บ้าน" in kk8_moo_
BOGUS_INST_RE = re.compile(
    r"^บ้าน(?:สถานีตำรวจ|สภ\.|โรงพยาบาล|รพ\.|โรงเรียน|รร\.|ที่ว่าการอำเภอ|เทศบาล|อบต\.|"
    r"ศาลจังหวัด|ศาลแขวง|ศาลเยาวชน|เรือนจำ|ไปรษณีย์|ธนาคาร|ปั๊ม|เซเว่น|โลตัส|บิ๊กซี|แม็คโคร|"
    r"มหาวิทยาลัย|วิทยาลัย|การไฟฟ้า|การประปา|สำนักงาน|หน่วยบริการ|ศูนย์ราชการ)"
)

# Common English brand/chain names -> standard Thai display names
BRAND_EXACT_OR_PREFIX: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"^7[\-\s]?elev(?:en)?\b.*", re.I), "เซเว่น อีเลฟเว่น"),
    (re.compile(r"^ptt(?:\s+station|\s+gas|\s+oil)?\b.*", re.I), "ปั๊มน้ำมัน ปตท."),
    (re.compile(r"^pt(?:\s+station|\s+gas|\s+max)?\b.*", re.I), "ปั๊มน้ำมัน พีที"),
    (re.compile(r"^bangchak\b.*", re.I), "ปั๊มน้ำมันบางจาก"),
    (re.compile(r"^shell\b.*", re.I), "ปั๊มน้ำมันเชลล์"),
    (re.compile(r"^caltex\b.*", re.I), "ปั๊มน้ำมันคาลเท็กซ์"),
    (re.compile(r"^esso\b.*", re.I), "ปั๊มน้ำมันเอสโซ่"),
    (re.compile(r"^susco\b.*", re.I), "ปั๊มน้ำมันซัสโก้"),
    (re.compile(r"^cosmo\b.*", re.I), "ปั๊มน้ำมันคอสโม"),
    (re.compile(r"^mini\s*big\s*c\b.*", re.I), "มินิบิ๊กซี"),
    (re.compile(r"^big\s*c\b.*", re.I), "บิ๊กซี"),
    (re.compile(r"^(?:tesco\s*)?lotus(?:'?s)?(?:\s*go\s*fresh|\s*express)?\b.*", re.I), "โลตัส"),
    (re.compile(r"^makro\b.*", re.I), "แม็คโคร"),
    (re.compile(r"^cj(?:\s*more|\s*express|\s*supermarket)?\b.*", re.I), "ซีเจ มอร์"),
    (re.compile(r"^108\s*shop\b.*", re.I), "108 ช็อป"),
    (re.compile(r"^family\s*mart\b.*", re.I), "แฟมิลี่มาร์ท"),
    (re.compile(r"^tops\b.*", re.I), "ท็อปส์"),
    (re.compile(r"^cafe\s*amazon\b.*", re.I), "คาเฟ่ อเมซอน"),
    (re.compile(r"^inthanin\b.*", re.I), "กาแฟอินทนิล"),
    (re.compile(r"^punthai\b.*", re.I), "กาแฟพันธุ์ไทย"),
    (re.compile(r"^starbucks\b.*", re.I), "สตาร์บัคส์"),
    (re.compile(r"^kfc\b.*", re.I), "เคเอฟซี"),
    (re.compile(r"^pizza\s*company\b.*", re.I), "เดอะ พิซซ่า คอมปะนี"),
    (re.compile(r"^swensen(?:'?s)?\b.*", re.I), "สเวนเซ่นส์"),
    (re.compile(r"^mk\s*restaurant\b.*", re.I), "เอ็มเค สุกี้"),
    (re.compile(r"^5\s*star\b.*", re.I), "ไก่ย่างห้าดาว"),
    (re.compile(r"^(?:kbank|kasikorn)\b.*", re.I), "ธนาคารกสิกรไทย"),
    (re.compile(r"^(?:scb|siam\s*commercial)\b.*", re.I), "ธนาคารไทยพาณิชย์"),
    (re.compile(r"^(?:ktb|krungthai)\b.*", re.I), "ธนาคารกรุงไทย"),
    (re.compile(r"^(?:bbl|bangkok\s*bank)\b.*", re.I), "ธนาคารกรุงเทพ"),
    (re.compile(r"^(?:gsb|government\s*savings)\b.*", re.I), "ธนาคารออมสิน"),
    (re.compile(r"^(?:baac)\b.*", re.I), "ธนาคารเพื่อการเกษตรและสหกรณ์การเกษตร (ธ.ก.ส.)"),
    (re.compile(r"^(?:ttb|tmb)\b.*", re.I), "ธนาคารทีทีบี"),
    (re.compile(r"^(?:krungsri|bay)\b.*", re.I), "ธนาคารกรุงศรีอยุธยา"),
    (re.compile(r"^atm\b.*", re.I), "ตู้เอทีเอ็ม"),
    (re.compile(r"^b-?quik\b.*", re.I), "บี-ควิก"),
    (re.compile(r"^cockpit\b.*", re.I), "ค็อกพิท"),
]

# Key 8-district bounding box for coordinate audit
KK8_BOUNDS = (15.58, 102.25, 16.22, 102.98)


def has_thai(s: str) -> bool:
    return bool(THAI_RE.search(s))


def is_en_only(s: str) -> bool:
    return (not has_thai(s)) and bool(LATIN_RE.search(s))


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (
        math.sin(dlat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def append_name_en(item: dict[str, Any], orig: str) -> None:
    orig = orig.strip()
    if not orig:
        return
    cur = str(item.get("name_en") or "").strip()
    if orig.lower() in cur.lower():
        return
    item["name_en"] = f"{cur} {orig}".strip() if cur else orig


def longdo_search(keyword: str, lat: float, lon: float, span: str = "2km") -> list[dict[str, Any]]:
    params = urllib.parse.urlencode({
        "key": LONGDO_KEY,
        "keyword": keyword,
        "lat": f"{lat:.5f}",
        "lon": f"{lon:.5f}",
        "span": span,
        "limit": 3,
    })
    url = f"{LONGDO_SEARCH_URL}?{params}"
    req = urllib.request.Request(url, headers={"User-Agent": "MyMapAudit/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        return data.get("data") or []
    except Exception:
        return []


def map_brand_thai(name: str) -> str | None:
    for pat, thai_name in BRAND_EXACT_OR_PREFIX:
        if pat.match(name.strip()):
            return thai_name
    return None


def main() -> None:
    places: list[dict[str, Any]] = json.loads(PLACES_PATH.read_text(encoding="utf-8"))
    pois: list[dict[str, Any]] = json.loads(POIS_PATH.read_text(encoding="utf-8"))

    # 1. Remove bogus institution-prefixed entries from khonkaen_places.json
    cleaned_places: list[dict[str, Any]] = []
    removed_bogus: list[str] = []
    for item in places:
        if BOGUS_INST_RE.search(item["name"]):
            removed_bogus.append(f"{item['id']}: {item['name']}")
            continue
        cleaned_places.append(item)
    print(f"[step1] Removed {len(removed_bogus)} bogus institution-prefixed entries from khonkaen_places.json")
    for r in removed_bogus[:10]:
        print("  -", r)

    # 2. Brand-dictionary Thai conversion for POIs
    brand_converted = 0
    for item in pois:
        if is_en_only(item["name"]):
            thai = map_brand_thai(item["name"])
            if thai:
                orig = item["name"]
                append_name_en(item, orig)
                item["name"] = thai
                brand_converted += 1
    print(f"[step2] Converted {brand_converted} English chain/brand POIs to Thai")

    # 3. Longdo Map API lookup for remaining English-only places & POIs + 8-district key gov/police/hospital/court POIs
    en_targets: list[tuple[str, dict[str, Any]]] = []
    for item in cleaned_places:
        if is_en_only(item["name"]):
            en_targets.append(("place", item))
    for item in pois:
        if is_en_only(item["name"]):
            en_targets.append(("poi", item))

    key_gov_re = re.compile(r"(?:สถานีตำรวจ|สภ\.|ศาลจังหวัด|ที่ว่าการอำเภอ|โรงพยาบาล|เทศบาล)")
    gov_targets: list[dict[str, Any]] = []
    s, w, n, e = KK8_BOUNDS
    for item in pois:
        if (
            s <= item["lat"] <= n
            and w <= item["lng"] <= e
            and item.get("place_type") in ("government", "justice", "hospital")
            and key_gov_re.search(item["name"])
        ):
            gov_targets.append(item)

    print(
        f"[step3] Querying Longdo Map for {len(en_targets)} remaining English-only records "
        f"+ {len(gov_targets)} key 8-district gov/police/hospital POIs ..."
    )

    longdo_thai_converted = 0
    longdo_coords_fixed = 0
    gov_coords_fixed = 0

    def process_en(kind: str, item: dict[str, Any]) -> tuple[bool, bool]:
        orig = item["name"]
        lat, lng = float(item["lat"]), float(item["lng"])
        results = longdo_search(orig, lat, lng, span="2km")
        best = None
        best_d = 1e9
        max_r = 500.0 if kind == "place" else 300.0
        for r in results:
            rname = str(r.get("name") or "").strip()
            rlat = r.get("lat")
            rlon = r.get("lon")
            if not rname or rlat is None or rlon is None or not has_thai(rname):
                continue
            d = haversine_m(lat, lng, float(rlat), float(rlon))
            if d <= max_r and d < best_d:
                best_d = d
                best = (rname, float(rlat), float(rlon), d)
        if best:
            append_name_en(item, orig)
            item["name"] = best[0]
            coord_changed = False
            if 15.0 <= best[3] <= 300.0:
                item["lat"] = round(best[1], 6)
                item["lng"] = round(best[2], 6)
                coord_changed = True
            return True, coord_changed
        return False, False

    def process_gov(item: dict[str, Any]) -> bool:
        name = item["name"]
        lat, lng = float(item["lat"]), float(item["lng"])
        results = longdo_search(name, lat, lng, span="3km")
        for r in results:
            rname = str(r.get("name") or "").strip()
            rlat = r.get("lat")
            rlon = r.get("lon")
            if not rname or rlat is None or rlon is None:
                continue
            # Require strong name match
            if name in rname or rname in name:
                d = haversine_m(lat, lng, float(rlat), float(rlon))
                if 25.0 <= d <= 1200.0:
                    item["lat"] = round(float(rlat), 6)
                    item["lng"] = round(float(rlon), 6)
                    return True
        return False

    with ThreadPoolExecutor(max_workers=12) as pool:
        en_futs = [pool.submit(process_en, k, it) for k, it in en_targets]
        gov_futs = [pool.submit(process_gov, it) for it in gov_targets]
        for f in as_completed(en_futs):
            thai_ok, coord_ok = f.result()
            if thai_ok:
                longdo_thai_converted += 1
            if coord_ok:
                longdo_coords_fixed += 1
        for f in as_completed(gov_futs):
            if f.result():
                gov_coords_fixed += 1

    print(
        f"[step3] Longdo converted {longdo_thai_converted} English->Thai, "
        f"fixed {longdo_coords_fixed} EN coords, fixed {gov_coords_fixed} key 8-district gov/police/hospital coords"
    )

    # Save updated files
    PLACES_PATH.write_text(
        json.dumps(cleaned_places, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    POIS_PATH.write_text(
        json.dumps(pois, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"[done] Saved {PLACES_PATH.name} ({len(cleaned_places):,}) and {POIS_PATH.name} ({len(pois):,})")


if __name__ == "__main__":
    main()
