#!/usr/bin/env python3
"""Thorough, rate-limit-safe district-by-district Longdo Map audit & calibration
for the remaining 7 core Khon Kaen districts:
  1. บ้านไผ่ (Ban Phai)
  2. ชนบท (Chonnabot)
  3. โนนศิลา (Non Sila)
  4. แวงใหญ่ (Waeng Yai)
  5. แวงน้อย (Waeng Noi)
  6. หนองสองห้อง (Nong Song Hong)
  7. เปือยน้อย (Pueai Noi)

For each district:
  - Verifies a comprehensive checklist of major institutions (snaps >= 5m drift,
    adds missing major landmarks directly from Longdo Map)
  - Audits all existing key POIs (government, justice, hospital, school, fuel,
    temple, market) in that district with gentle pacing (zero rate-limiting)
"""

from __future__ import annotations

import json
import math
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
POIS_PATH = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"

LONGDO_KEY = "dc97cc7d9595520bb193ae8acdad2db5"
LONGDO_URL = "https://search.longdo.com/mapsearch/json/search"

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

# (district_th, center_lat, center_lon, bbox(s,w,n,e), major_checklist[(kw, match_sub, ptype, fallback_id)])
DISTRICTS: list[dict[str, Any]] = [
    {
        "name": "บ้านไผ่",
        "slug": "banphai",
        "center": (16.060, 102.731),
        "bbox": (15.93, 102.63, 16.22, 102.93),
        "majors": [
            ("ที่ว่าการอำเภอบ้านไผ่", "ที่ว่าการอำเภอบ้านไผ่", "government", "bp_district_office"),
            ("สถานีตำรวจภูธรบ้านไผ่", "ตำรวจภูธรบ้านไผ่", "government", "bp_police"),
            ("โรงพยาบาลบ้านไผ่", "โรงพยาบาลบ้านไผ่", "hospital", "bp_hospital"),
            ("เทศบาลเมืองบ้านไผ่", "เทศบาลเมืองบ้านไผ่", "government", "bp_municipality"),
            ("สถานีรถไฟบ้านไผ่", "สถานีรถไฟบ้านไผ่", "market", "bp_train"),
            ("ที่ทำการไปรษณีย์บ้านไผ่", "ไปรษณีย์บ้านไผ่", "government", "bp_post"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอบ้านไผ่", "การไฟฟ้า", "government", "bp_pea"),
            ("การประปาส่วนภูมิภาค สาขาบ้านไผ่", "การประปา", "government", "bp_pwa"),
            ("สำนักงานที่ดินจังหวัดขอนแก่น สาขาบ้านไผ่", "สำนักงานที่ดิน", "government", "bp_land"),
            ("โรงเรียนบ้านไผ่", "โรงเรียนบ้านไผ่", "school", "bp_school_main"),
            ("วิทยาลัยการอาชีพบ้านไผ่", "วิทยาลัยการอาชีพบ้านไผ่", "school", "bp_vocational"),
            ("โลตัส บ้านไผ่", "โลตัส", "market", "bp_lotus"),
            ("บิ๊กซี บ้านไผ่", "บิ๊กซี", "market", "bp_bigc"),
            ("วัดจันทรประสิทธิ์ บ้านไผ่", "จันทรประสิทธิ์", "temple", "bp_wat_jan"),
        ],
    },
    {
        "name": "ชนบท",
        "slug": "chonnabot",
        "center": (16.088, 102.622),
        "bbox": (15.96, 102.45, 16.22, 102.72),
        "majors": [
            ("ที่ว่าการอำเภอชนบท", "ที่ว่าการอำเภอชนบท", "government", "cb_district_office"),
            ("สถานีตำรวจภูธรชนบท", "ตำรวจภูธรชนบท", "government", "cb_police"),
            ("โรงพยาบาลชนบท", "โรงพยาบาลชนบท", "hospital", "cb_hospital"),
            ("เทศบาลตำบลชนบท", "เทศบาลตำบลชนบท", "government", "cb_municipality"),
            ("ที่ทำการไปรษณีย์ชนบท", "ไปรษณีย์ชนบท", "government", "cb_post"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอชนบท", "การไฟฟ้า", "government", "cb_pea"),
            ("โรงเรียนชนบทศึกษา", "ชนบทศึกษา", "school", "cb_school_main"),
            ("วัดสระทอง ชนบท", "วัดสระทอง", "temple", "cb_wat_sathong"),
            ("ศาลาไหมไทย ชนบท", "ศาลาไหมไทย", "tourism", "cb_silk"),
        ],
    },
    {
        "name": "โนนศิลา",
        "slug": "nonsila",
        "center": (15.974, 102.670),
        "bbox": (15.88, 102.56, 16.05, 102.79),
        "majors": [
            ("ที่ว่าการอำเภอโนนศิลา", "ที่ว่าการอำเภอโนนศิลา", "government", "ns_district_office"),
            ("สถานีตำรวจภูธรโนนศิลา", "ตำรวจภูธรโนนศิลา", "government", "ns_police"),
            ("โรงพยาบาลโนนศิลา", "โรงพยาบาลโนนศิลา", "hospital", "ns_hospital"),
            ("เทศบาลตำบลโนนศิลา", "เทศบาลตำบลโนนศิลา", "government", "ns_municipality"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอโนนศิลา", "การไฟฟ้า", "government", "ns_pea"),
            ("โรงเรียนโนนศิลาวิทยาคม", "โนนศิลาวิทยาคม", "school", "ns_school_main"),
            ("สถานีรถไฟโนนศิลา", "สถานีรถไฟโนนศิลา", "market", "ns_train"),
        ],
    },
    {
        "name": "แวงใหญ่",
        "slug": "waengyai",
        "center": (15.960, 102.548),
        "bbox": (15.86, 102.42, 16.05, 102.62),
        "majors": [
            ("ที่ว่าการอำเภอแวงใหญ่", "ที่ว่าการอำเภอแวงใหญ่", "government", "wy_district_office"),
            ("สถานีตำรวจภูธรแวงใหญ่", "ตำรวจภูธรแวงใหญ่", "government", "wy_police"),
            ("โรงพยาบาลแวงใหญ่", "โรงพยาบาลแวงใหญ่", "hospital", "wy_hospital"),
            ("เทศบาลตำบลแวงใหญ่", "เทศบาลตำบลแวงใหญ่", "government", "wy_municipality"),
            ("ที่ทำการไปรษณีย์แวงใหญ่", "ไปรษณีย์แวงใหญ่", "government", "wy_post"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอแวงใหญ่", "การไฟฟ้า", "government", "wy_pea"),
            ("โรงเรียนแวงใหญ่วิทยาคม", "แวงใหญ่วิทยาคม", "school", "wy_school_main"),
        ],
    },
    {
        "name": "แวงน้อย",
        "slug": "waengnoi",
        "center": (15.804, 102.416),
        "bbox": (15.65, 102.25, 15.92, 102.52),
        "majors": [
            ("ที่ว่าการอำเภอแวงน้อย", "ที่ว่าการอำเภอแวงน้อย", "government", "wn_district_office"),
            ("สถานีตำรวจภูธรแวงน้อย", "ตำรวจภูธรแวงน้อย", "government", "wn_police"),
            ("โรงพยาบาลแวงน้อย", "โรงพยาบาลแวงน้อย", "hospital", "wn_hospital"),
            ("เทศบาลตำบลแวงน้อย", "เทศบาลตำบลแวงน้อย", "government", "wn_municipality"),
            ("ที่ทำการไปรษณีย์แวงน้อย", "ไปรษณีย์แวงน้อย", "government", "wn_post"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอแวงน้อย", "การไฟฟ้า", "government", "wn_pea"),
            ("โรงเรียนแวงน้อยศึกษา", "แวงน้อยศึกษา", "school", "wn_school_main"),
            ("วัดสว่างอารมณ์ แวงน้อย", "สว่างอารมณ์", "temple", "wn_wat_sawang"),
        ],
    },
    {
        "name": "หนองสองห้อง",
        "slug": "nongsonghong",
        "center": (15.733, 102.795),
        "bbox": (15.58, 102.66, 15.90, 102.98),
        "majors": [
            ("ที่ว่าการอำเภอหนองสองห้อง", "ที่ว่าการอำเภอหนองสองห้อง", "government", "nsh_district_office"),
            ("สถานีตำรวจภูธรหนองสองห้อง", "ตำรวจภูธรหนองสองห้อง", "government", "nsh_police"),
            ("โรงพยาบาลหนองสองห้อง", "โรงพยาบาลหนองสองห้อง", "hospital", "nsh_hospital"),
            ("เทศบาลตำบลหนองสองห้อง", "เทศบาลตำบลหนองสองห้อง", "government", "nsh_municipality"),
            ("ที่ทำการไปรษณีย์หนองสองห้อง", "ไปรษณีย์หนองสองห้อง", "government", "nsh_post"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอหนองสองห้อง", "การไฟฟ้า", "government", "nsh_pea"),
            ("สำนักงานที่ดินจังหวัดขอนแก่น สาขาหนองสองห้อง", "สำนักงานที่ดิน", "government", "nsh_land"),
            ("โรงเรียนหนองสองห้องวิทยา", "หนองสองห้องวิทยา", "school", "nsh_school_main"),
            ("วิทยาลัยเทคโนโลยีและการจัดการหนองสองห้อง", "วิทยาลัยเทคโนโลยีและการจัดการหนองสองห้อง", "school", "nsh_vocational"),
            ("โลตัส หนองสองห้อง", "โลตัส", "market", "nsh_lotus"),
        ],
    },
    {
        "name": "เปือยน้อย",
        "slug": "pueainoi",
        "center": (15.872, 102.906),
        "bbox": (15.78, 102.79, 15.98, 102.99),
        "majors": [
            ("ที่ว่าการอำเภอเปือยน้อย", "ที่ว่าการอำเภอเปือยน้อย", "government", "pn_district_office"),
            ("สถานีตำรวจภูธรเปือยน้อย", "ตำรวจภูธรเปือยน้อย", "government", "pn_police"),
            ("โรงพยาบาลเปือยน้อย", "โรงพยาบาลเปือยน้อย", "hospital", "pn_hospital"),
            ("เทศบาลตำบลเปือยน้อย", "เทศบาลตำบลเปือยน้อย", "government", "pn_municipality"),
            ("การไฟฟ้าส่วนภูมิภาคอำเภอเปือยน้อย", "การไฟฟ้า", "government", "pn_pea"),
            ("โรงเรียนเปือยน้อยศึกษา", "เปือยน้อยศึกษา", "school", "pn_school_main"),
            ("ปราสาทเปือยน้อย", "ปราสาทเปือยน้อย", "tourism", "pn_prasat"),
        ],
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


def longdo_search(keyword: str, lat: float, lon: float, span: str = "10km") -> list[dict[str, Any]]:
    params = urllib.parse.urlencode({
        "key": LONGDO_KEY,
        "keyword": keyword,
        "lat": f"{lat:.5f}",
        "lon": f"{lon:.5f}",
        "span": span,
        "limit": 5,
    })
    url = f"{LONGDO_URL}?{params}"
    for attempt in range(2):
        time.sleep(0.18 if attempt == 0 else 0.8)
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "MyMapKK7Audit/1.0"})
            with urllib.request.urlopen(req, timeout=10) as resp:
                data = json.loads(resp.read().decode("utf-8"))
            rows = data.get("data") or []
            if rows or attempt == 1:
                return rows
        except Exception:
            if attempt == 1:
                return []
    return []


def audit_district(d: dict[str, Any], pois: list[dict[str, Any]]) -> tuple[int, int, int]:
    dname = d["name"]
    clat, clon = d["center"]
    s, w, n, e = d["bbox"]
    print(f"\n================ อ.{dname} ================", flush=True)

    major_fixed = 0
    major_added = 0
    major_ok = 0

    for kw, sub, ptype, fid in d["majors"]:
        res = longdo_search(kw, clat, clon, span="12km")
        # Pick the best matching Longdo hit inside or near the district bbox
        top = None
        for r in res:
            rlat, rlon = r.get("lat"), r.get("lon")
            if rlat is None or rlon is None:
                continue
            rlat, rlon = float(rlat), float(rlon)
            if not (s - 0.05 <= rlat <= n + 0.05 and w - 0.05 <= rlon <= e + 0.05):
                continue
            rname = str(r.get("name") or "")
            if sub in rname or is_match(kw, rname) or top is None:
                top = (rname.strip() or kw, round(rlat, 6), round(rlon, 6))
                if sub in rname or is_match(kw, rname):
                    break
        if top is None:
            print(f"  [SKIP-LD] {kw}", flush=True)
            continue

        ld_name, ld_lat, ld_lon = top
        hits = [
            it for it in pois
            if (sub in it["name"])
            and (s - 0.03 <= float(it["lat"]) <= n + 0.03 and w - 0.03 <= float(it["lng"]) <= e + 0.03)
        ]
        if hits:
            hits.sort(key=lambda it: haversine_m(it["lat"], it["lng"], ld_lat, ld_lon))
            it = hits[0]
            dist = haversine_m(it["lat"], it["lng"], ld_lat, ld_lon)
            if 5.0 <= dist <= 3500.0:
                it["lat"] = ld_lat
                it["lng"] = ld_lon
                major_fixed += 1
                print(f"  [FIXED {dist:6.1f}m] {it['name']} -> {ld_lat}, {ld_lon} (Longdo: {ld_name})", flush=True)
            else:
                major_ok += 1
                print(f"  [OK    {dist:6.1f}m] {it['name']} @ {it['lat']}, {it['lng']}", flush=True)
        else:
            pois.append({
                "id": fid,
                "name": ld_name,
                "name_en": f"อ.{dname}",
                "place_type": ptype,
                "soi": "",
                "road": "",
                "lat": ld_lat,
                "lng": ld_lon,
            })
            major_added += 1
            print(f"  [ADDED        ] {ld_name} -> {ld_lat}, {ld_lon}", flush=True)

    # Also audit all existing gov/hospital/justice + labeled schools/temples in this district
    sub_targets = [
        it for it in pois
        if it.get("place_type") in ("government", "justice", "hospital", "school", "temple")
        and (f"อ.{dname}" in str(it.get("name_en") or "") or f"อำเภอ{dname}" in str(it.get("name") or ""))
        and (s <= float(it["lat"]) <= n and w <= float(it["lng"]) <= e)
    ]
    sub_fixed = 0
    for it in sub_targets:
        raw = str(it.get("name") or "").strip()
        q = clean_query(raw)
        if len(q) < 4 or canon_name(q) in GENERIC_NAMES:
            continue
        lat, lng = float(it["lat"]), float(it["lng"])
        res = longdo_search(q, lat, lng, span="4km")
        best = None
        for r in res:
            rname = str(r.get("name") or "").strip()
            rlat, rlon = r.get("lat"), r.get("lon")
            if not rname or rlat is None or rlon is None:
                continue
            if not is_match(raw, rname):
                continue
            dist = haversine_m(lat, lng, float(rlat), float(rlon))
            if 10.0 <= dist <= 2500.0:
                if best is None or dist < best[2]:
                    best = (round(float(rlat), 6), round(float(rlon), 6), dist, rname)
        if best is not None:
            it["lat"] = best[0]
            it["lng"] = best[1]
            sub_fixed += 1
            print(f"  [POI   {best[2]:6.1f}m] {raw} -> {best[0]}, {best[1]}", flush=True)

    print(
        f"[summary อ.{dname}] majors: ok={major_ok}, fixed={major_fixed}, added={major_added} | "
        f"other POIs checked={len(sub_targets)}, fixed={sub_fixed}",
        flush=True,
    )
    return major_fixed + sub_fixed, major_added, len(sub_targets)


def main() -> None:
    selected = set(sys.argv[1:])
    pois: list[dict[str, Any]] = json.loads(POIS_PATH.read_text(encoding="utf-8"))
    total_fixed = 0
    total_added = 0
    for d in DISTRICTS:
        if selected and d["slug"] not in selected:
            continue
        fx, ad, _ = audit_district(d, pois)
        total_fixed += fx
        total_added += ad
        # Save progressively after each district
        POIS_PATH.write_text(json.dumps(pois, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"\n[ALL DONE] total_fixed={total_fixed}, total_added={total_added}, total_pois={len(pois):,}", flush=True)


if __name__ == "__main__":
    main()
