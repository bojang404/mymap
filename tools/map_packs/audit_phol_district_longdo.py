#!/usr/bin/env python3
"""Precision Longdo Map coordinate audit & calibration for ALL key landmarks
in Amphoe Phol (อ.พล), Khon Kaen.

Snaps every high-confidence match with drift >= 5m directly to Longdo Map's
exact coordinates and prints a verification table for major Phol landmarks.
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

LONGDO_KEY = "dc97cc7d9595520bb193ae8acdad2db5"
LONGDO_SEARCH_URL = "https://search.longdo.com/mapsearch/json/search"

# Amphoe Phol bounding box
PHOL_S, PHOL_W, PHOL_N, PHOL_E = 15.65, 102.45, 15.95, 102.78
KEY_CATS = {"government", "justice", "hospital", "school", "fuel", "temple", "market"}

PAREN_RE = re.compile(r"\([^)]*\)|（[^）]*）")
STRIP_RE = re.compile(r"[\s\-\.\(\)（）/]+")

ABBREV_CANON: list[tuple[str, str]] = [
    ("สถานีตำรวจภูธร", "สภ"),
    ("โรงพยาบาลส่งเสริมสุขภาพตำบล", "รพสต"),
    ("โรงพยาบาล", "รพ"),
    ("โรงเรียน", "รร"),
    ("องค์การบริหารส่วนตำบล", "อบต"),
    ("เทศบาลตำบล", "ทต"),
    ("เทศบาลเมือง", "ทม"),
    ("ที่ว่าการอำเภอ", "อำเภอ"),
    ("การไฟฟ้าส่วนภูมิภาค", "กฟภ"),
    ("การประปาส่วนภูมิภาค", "กปภ"),
    ("สำนักงานที่ดินจังหวัดขอนแก่น", "สำนักงานที่ดิน"),
    ("ปั๊มน้ำมัน", ""),
    ("สถานีบริการน้ำมัน", ""),
]

GENERIC_NAMES = {
    "เซเว่นอีเลฟเว่น", "7eleven", "ปตท", "พีที", "บางจาก", "เชลล์",
    "คาลเท็กซ์", "เอสโซ่", "ซัสโก้", "โลตัส", "บิ๊กซี", "มินิบิ๊กซี",
    "แม็คโคร", "ซีเจมอร์", "108ช็อป", "คาเฟ่อเมซอน", "ตู้เอทีเอ็ม", "atm",
    "ธนาคารกสิกรไทย", "ธนาคารไทยพาณิชย์", "ธนาคารกรุงไทย", "ธนาคารกรุงเทพ",
    "ธนาคารออมสิน", "ธกส",
}

MAJOR_PHOL_CHECKLIST = [
    "ศาลจังหวัดพล",
    "ที่ว่าการอำเภอพล",
    "สถานีตำรวจภูธรพล",
    "โรงพยาบาลพล",
    "เทศบาลเมืองเมืองพล",
    "สถานีรถไฟเมืองพล",
    "ไปรษณีย์พล",
    "การไฟฟ้าส่วนภูมิภาคอำเภอพล",
    "การประปาส่วนภูมิภาค สาขาพล",
    "สำนักงานที่ดินจังหวัดขอนแก่น สาขาพล",
    "โรงเรียนเมืองพลพิทยาคม",
    "โรงเรียนพล",
    "เรือนจำอำเภอพล",
]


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
    return re.sub(r"\s+", " ", PAREN_RE.sub(" ", name)).strip()


def canon_name(name: str) -> str:
    s = clean_query(name).lower()
    for full, short in ABBREV_CANON:
        s = s.replace(full, short)
    return STRIP_RE.sub("", s)


def is_match(our_name: str, longdo_name: str) -> bool:
    a = canon_name(our_name)
    b = canon_name(longdo_name)
    if len(a) < 4 or len(b) < 4:
        return False
    if a in GENERIC_NAMES or b in GENERIC_NAMES:
        return False
    if a == b:
        return True
    shorter, longer = (a, b) if len(a) <= len(b) else (b, a)
    return len(shorter) >= 5 and shorter in longer and (len(shorter) / len(longer)) >= 0.50


def longdo_search(keyword: str, lat: float, lon: float, span: str = "5km") -> list[dict[str, Any]]:
    params = urllib.parse.urlencode({
        "key": LONGDO_KEY,
        "keyword": keyword,
        "lat": f"{lat:.5f}",
        "lon": f"{lon:.5f}",
        "span": span,
        "limit": 5,
    })
    url = f"{LONGDO_SEARCH_URL}?{params}"
    req = urllib.request.Request(url, headers={"User-Agent": "MyMapPholAudit/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        return data.get("data") or []
    except Exception:
        return []


def audit_one(item: dict[str, Any]) -> tuple[bool, float, str]:
    raw = str(item.get("name") or "").strip()
    q = clean_query(raw)
    if len(q) < 4 or canon_name(q) in GENERIC_NAMES:
        return False, 0.0, ""
    lat, lng = float(item["lat"]), float(item["lng"])
    is_inst = item.get("place_type") in ("government", "justice", "hospital")
    max_drift = 3000.0 if is_inst else 1500.0

    results = longdo_search(q, lat, lng, span="5km" if is_inst else "3km")
    best: tuple[float, float, float, str] | None = None
    for r in results:
        rname = str(r.get("name") or "").strip()
        rlat, rlon = r.get("lat"), r.get("lon")
        if not rname or rlat is None or rlon is None:
            continue
        if not is_match(raw, rname):
            continue
        d = haversine_m(lat, lng, float(rlat), float(rlon))
        if 5.0 <= d <= max_drift:
            if best is None or d < best[2]:
                best = (float(rlat), float(rlon), d, rname)
    if best is not None:
        item["lat"] = round(best[0], 6)
        item["lng"] = round(best[1], 6)
        return True, best[2], best[3]
    return False, 0.0, ""


def main() -> None:
    pois: list[dict[str, Any]] = json.loads(POIS_PATH.read_text(encoding="utf-8"))
    phol_targets = [
        it for it in pois
        if it.get("place_type") in KEY_CATS
        and (
            "อ.พล" in str(it.get("name_en") or "")
            or "อำเภอพล" in str(it.get("name") or "")
            or (PHOL_S <= float(it["lat"]) <= PHOL_N and PHOL_W <= float(it["lng"]) <= PHOL_E)
        )
    ]
    print(f"[phol-audit] Checking {len(phol_targets)} key landmarks in Amphoe Phol against Longdo Map (threshold >= 5m) ...")

    fixes: list[tuple[str, str, float, float, float]] = []
    with ThreadPoolExecutor(max_workers=14) as pool:
        futs = {pool.submit(audit_one, it): it for it in phol_targets}
        for f in as_completed(futs):
            ok, dist, matched = f.result()
            if ok:
                it = futs[f]
                fixes.append((it["name"], matched, dist, it["lat"], it["lng"]))

    fixes.sort(key=lambda x: -x[2])
    print(f"[phol-audit] Snapped {len(fixes)} Amphoe Phol landmarks to exact Longdo Map coordinates:")
    for orig, matched, dist, lat, lng in fixes[:30]:
        print(f"  - {orig} --> {matched} (moved {dist:.1f}m -> {lat}, {lng})")

    # Verify major Phol checklist
    print("\n=== Major Amphoe Phol Landmarks Verification ===")
    for kw in MAJOR_PHOL_CHECKLIST:
        ld = longdo_search(kw, 15.815, 102.600, span="8km")
        ld_top = next((r for r in ld if is_match(kw, str(r.get("name") or ""))), ld[0] if ld else None)
        matches = [it for it in pois if is_match(kw, it["name"]) and PHOL_S <= float(it["lat"]) <= PHOL_N and PHOL_W <= float(it["lng"]) <= PHOL_E]
        if matches and ld_top:
            m0 = matches[0]
            d = haversine_m(m0["lat"], m0["lng"], float(ld_top["lat"]), float(ld_top["lon"]))
            if d >= 5.0 and d <= 3000.0:
                m0["lat"] = round(float(ld_top["lat"]), 6)
                m0["lng"] = round(float(ld_top["lon"]), 6)
                print(f"  [FIXED {d:.1f}m] {m0['name']} -> {m0['lat']}, {m0['lng']}")
            else:
                print(f"  [OK {d:.1f}m] {m0['name']} -> {m0['lat']}, {m0['lng']}")
        elif ld_top:
            print(f"  [MISSING in pack] {kw} (Longdo: {ld_top.get('name')} @ {ld_top.get('lat')}, {ld_top.get('lon')})")
        else:
            print(f"  [NOT FOUND] {kw}")

    POIS_PATH.write_text(json.dumps(pois, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"\n[done] Saved {POIS_PATH.name} ({len(pois):,} total POIs)")


if __name__ == "__main__":
    main()
