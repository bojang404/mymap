#!/usr/bin/env python3
"""Comprehensive Longdo Map coordinate calibration for key landmarks in:
  - `assets/map_packs/khonkaen_pois.json` (all 8-district key categories + all 26-district gov/justice/hospital)
  - `assets/map_packs/th_justice_agencies.json` (all 235 nationwide justice agencies)

Uses Thai institutional abbreviation normalization (สภ./สถานีตำรวจภูธร, รพ./โรงพยาบาล,
รร./โรงเรียน, อบต./องค์การบริหารส่วนตำบล, รพ.สต./โรงพยาบาลส่งเสริมสุขภาพตำบล) and
strips parenthetical notes before querying Longdo Map Search API.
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
POIS_PATH = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"
JUSTICE_PATH = REPO_ROOT / "assets" / "map_packs" / "th_justice_agencies.json"

LONGDO_KEY = "dc97cc7d9595520bb193ae8acdad2db5"
LONGDO_SEARCH_URL = "https://search.longdo.com/mapsearch/json/search"

KK8_S, KK8_W, KK8_N, KK8_E = 15.58, 102.25, 16.22, 102.98
KK8_CATS = {"government", "justice", "hospital", "school", "fuel", "temple", "market"}
PROV_PRIORITY_CATS = {"government", "justice", "hospital"}

PAREN_RE = re.compile(r"\([^)]*\)|（[^）]*）")
STRIP_RE = re.compile(r"[\s\-\.\(\)（）/]+")

ABBREV_CANON: list[tuple[str, str]] = [
    ("สถานีตำรวจภูธร", "สภ"),
    ("สถานีตำรวจนครบาล", "สน"),
    ("โรงพยาบาลส่งเสริมสุขภาพตำบล", "รพสต"),
    ("โรงพยาบาล", "รพ"),
    ("โรงเรียน", "รร"),
    ("องค์การบริหารส่วนตำบล", "อบต"),
    ("เทศบาลตำบล", "ทต"),
    ("เทศบาลเมือง", "ทม"),
    ("เทศบาลนคร", "ทน"),
    ("ที่ว่าการอำเภอ", "อำเภอ"),
    ("การไฟฟ้าส่วนภูมิภาค", "กฟภ"),
    ("การประปาส่วนภูมิภาค", "กปภ"),
    ("สำนักงานที่ดินจังหวัดขอนแก่น", "สำนักงานที่ดิน"),
    ("ปั๊มน้ำมัน", ""),
    ("สถานีบริการน้ำมัน", ""),
]

# Skip generic brand names without branch names so we never snap to a different branch!
GENERIC_NAMES = {
    "เซเว่นอีเลฟเว่น",
    "7eleven",
    "ปตท",
    "พีที",
    "บางจาก",
    "เชลล์",
    "คาลเท็กซ์",
    "เอสโซ่",
    "ซัสโก้",
    "โลตัส",
    "บิ๊กซี",
    "มินิบิ๊กซี",
    "แม็คโคร",
    "ซีเจมอร์",
    "108ช็อป",
    "คาเฟ่อเมซอน",
    "ตู้เอทีเอ็ม",
    "atm",
    "ธนาคารกสิกรไทย",
    "ธนาคารไทยพาณิชย์",
    "ธนาคารกรุงไทย",
    "ธนาคารกรุงเทพ",
    "ธนาคารออมสิน",
    "ธกส",
}


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (
        math.sin(dlat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def clean_query(name: str) -> str:
    q = PAREN_RE.sub(" ", name).strip()
    q = re.sub(r"\s+", " ", q)
    return q


def canon_name(name: str) -> str:
    s = clean_query(name).lower()
    for full, short in ABBREV_CANON:
        s = s.replace(full, short)
    s = STRIP_RE.sub("", s)
    return s


def is_high_confidence_match(our_name: str, longdo_name: str) -> bool:
    a = canon_name(our_name)
    b = canon_name(longdo_name)
    if len(a) < 4 or len(b) < 4:
        return False
    if a in GENERIC_NAMES or b in GENERIC_NAMES:
        return False
    if a == b:
        return True
    # Substring match only if the shorter string is substantial (>= 6 chars) and >= 55% of longer
    shorter, longer = (a, b) if len(a) <= len(b) else (b, a)
    if len(shorter) >= 6 and shorter in longer and (len(shorter) / len(longer)) >= 0.55:
        return True
    return False


def longdo_search(keyword: str, lat: float, lon: float, span: str = "4km") -> list[dict[str, Any]]:
    params = urllib.parse.urlencode({
        "key": LONGDO_KEY,
        "keyword": keyword,
        "lat": f"{lat:.5f}",
        "lon": f"{lon:.5f}",
        "span": span,
        "limit": 4,
    })
    url = f"{LONGDO_SEARCH_URL}?{params}"
    req = urllib.request.Request(url, headers={"User-Agent": "MyMapLongdoAudit/2.0"})
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        return data.get("data") or []
    except Exception:
        return []


def audit_item(item: dict[str, Any], is_inst: bool) -> tuple[bool, float, str]:
    raw_name = str(item.get("name") or "").strip()
    q = clean_query(raw_name)
    if len(q) < 4 or canon_name(q) in GENERIC_NAMES:
        return False, 0.0, ""
    lat, lng = float(item["lat"]), float(item["lng"])
    max_drift = 3000.0 if is_inst else 1500.0
    results = longdo_search(q, lat, lng, span="5km" if is_inst else "3km")
    best: tuple[float, float, float, str] | None = None
    for r in results:
        rname = str(r.get("name") or "").strip()
        rlat = r.get("lat")
        rlon = r.get("lon")
        if not rname or rlat is None or rlon is None:
            continue
        if not is_high_confidence_match(raw_name, rname):
            continue
        d = haversine_m(lat, lng, float(rlat), float(rlon))
        if 15.0 <= d <= max_drift:
            if best is None or d < best[2]:
                best = (float(rlat), float(rlon), d, rname)
    if best is not None:
        item["lat"] = round(best[0], 6)
        item["lng"] = round(best[1], 6)
        return True, best[2], best[3]
    return False, 0.0, ""


def main() -> None:
    pois: list[dict[str, Any]] = json.loads(POIS_PATH.read_text(encoding="utf-8"))
    justice: list[dict[str, Any]] = json.loads(JUSTICE_PATH.read_text(encoding="utf-8"))

    targets: list[tuple[dict[str, Any], bool]] = []
    for item in pois:
        lat, lng = float(item["lat"]), float(item["lng"])
        pt = str(item.get("place_type") or "")
        in_kk8 = KK8_S <= lat <= KK8_N and KK8_W <= lng <= KK8_E
        if in_kk8 and pt in KK8_CATS:
            targets.append((item, pt in PROV_PRIORITY_CATS))
        elif (not in_kk8) and pt in PROV_PRIORITY_CATS:
            targets.append((item, True))

    print(
        f"[audit] Checking {len(targets):,} key Khon Kaen POIs + {len(justice):,} justice agencies "
        f"against Longdo Map ..."
    )

    poi_fixes: list[tuple[str, str, float]] = []
    justice_fixes: list[tuple[str, str, float]] = []

    with ThreadPoolExecutor(max_workers=16) as pool:
        p_futs = {pool.submit(audit_item, it, is_inst): it for it, is_inst in targets}
        j_futs = {pool.submit(audit_item, it, True): it for it in justice}
        for f in as_completed(p_futs):
            ok, dist, matched = f.result()
            if ok:
                poi_fixes.append((p_futs[f]["name"], matched, dist))
        for f in as_completed(j_futs):
            ok, dist, matched = f.result()
            if ok:
                justice_fixes.append((j_futs[f]["name"], matched, dist))

    poi_fixes.sort(key=lambda x: -x[2])
    justice_fixes.sort(key=lambda x: -x[2])

    print(f"[done] Fixed {len(poi_fixes)} Khon Kaen POIs and {len(justice_fixes)} justice agencies (drift >= 15m)")
    print("--- Top Khon Kaen POI calibrations ---")
    for orig, matched, dist in poi_fixes[:25]:
        print(f"  - {orig}  -->  {matched}  (moved {dist:.0f}m)")
    if justice_fixes:
        print("--- Justice agency calibrations ---")
        for orig, matched, dist in justice_fixes[:15]:
            print(f"  - {orig}  -->  {matched}  (moved {dist:.0f}m)")

    POIS_PATH.write_text(json.dumps(pois, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    JUSTICE_PATH.write_text(json.dumps(justice, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")


if __name__ == "__main__":
    main()
