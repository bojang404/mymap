#!/usr/bin/env python3
"""Merge curated Khon Kaen justice agencies (courts, prosecutors, legal execution,
probation, correctional facilities, juvenile center) into khonkaen_pois.json."""

from __future__ import annotations

import json
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
POIS_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json"

JUSTICE_AGENCIES = [
    # สำนักงานอัยการ
    {
        "id": "kk_justice_ago_kk",
        "name": "สำนักงานอัยการจังหวัดขอนแก่น",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (ถนนกลางเมือง)",
        "place_type": "government",
        "lat": 16.432500,
        "lng": 102.833600,
    },
    {
        "id": "kk_justice_ago_reg4",
        "name": "สำนักงานอัยการภาค 4",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (ถนนกสิกรทุ่งสร้าง)",
        "place_type": "government",
        "lat": 16.449200,
        "lng": 102.846500,
    },
    {
        "id": "kk_justice_ago_phon",
        "name": "สำนักงานอัยการจังหวัดพล",
        "name_en": "ต.เมืองพล อ.พล (125 ถนนเจริญสุข)",
        "place_type": "government",
        "lat": 15.803535,
        "lng": 102.602562,
    },
    {
        "id": "kk_justice_ago_chumphae",
        "name": "สำนักงานอัยการจังหวัดชุมแพ",
        "name_en": "ต.ชุมแพ อ.ชุมแพ (ถนนมลิวรรณ)",
        "place_type": "government",
        "lat": 16.557090,
        "lng": 102.070930,
    },
    # สำนักงานบังคับคดี
    {
        "id": "kk_justice_led_kk",
        "name": "สำนักงานบังคับคดีจังหวัดขอนแก่น",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (45/52 ถนนมิตรภาพ)",
        "place_type": "government",
        "lat": 16.463629,
        "lng": 102.832321,
    },
    {
        "id": "kk_justice_led_phon",
        "name": "สำนักงานบังคับคดีจังหวัดขอนแก่น สาขาพล",
        "name_en": "ต.เมืองพล อ.พล (214/12-14 ถนนมิตรภาพ)",
        "place_type": "government",
        "lat": 15.815200,
        "lng": 102.600200,
    },
    {
        "id": "kk_justice_led_chumphae",
        "name": "สำนักงานบังคับคดีจังหวัดขอนแก่น สาขาชุมแพ",
        "name_en": "ต.ชุมแพ อ.ชุมแพ (889/22-23 ม.1)",
        "place_type": "government",
        "lat": 16.542871,
        "lng": 102.102801,
    },
    # สำนักงานคุมประพฤติ
    {
        "id": "kk_justice_prob_kk",
        "name": "สำนักงานคุมประพฤติจังหวัดขอนแก่น",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (ถนนหน้าศูนย์ราชการ)",
        "place_type": "government",
        "lat": 16.441603,
        "lng": 102.832812,
    },
    {
        "id": "kk_justice_prob_phon",
        "name": "สำนักงานคุมประพฤติจังหวัดขอนแก่น สาขาพล",
        "name_en": "ต.เมืองพล อ.พล (1/120 ซอยดวงดาว 3)",
        "place_type": "government",
        "lat": 15.807500,
        "lng": 102.598500,
    },
    {
        "id": "kk_justice_prob_chumphae",
        "name": "สำนักงานคุมประพฤติจังหวัดขอนแก่น สาขาชุมแพ",
        "name_en": "ต.หนองไผ่ อ.ชุมแพ (ทล.12)",
        "place_type": "government",
        "lat": 16.535000,
        "lng": 102.120000,
    },
    # ศาล / ยุติธรรม / ทัณฑสถาน / สถานพินิจ
    {
        "id": "kk_justice_corrupt_reg4",
        "name": "ศาลอาญาคดีทุจริตและประพฤติมิชอบภาค 4",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (ศูนย์ราชการ)",
        "place_type": "government",
        "lat": 16.443172,
        "lng": 102.831462,
    },
    {
        "id": "kk_justice_moj_kk",
        "name": "สำนักงานยุติธรรมจังหวัดขอนแก่น",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (ศาลากลางจังหวัด)",
        "place_type": "government",
        "lat": 16.443150,
        "lng": 102.835678,
    },
    {
        "id": "kk_justice_corr_treat",
        "name": "ทัณฑสถานบำบัดพิเศษขอนแก่น",
        "name_en": "ต.ในเมือง อ.เมืองขอนแก่น (117 ถนนศรีจันทร์)",
        "place_type": "government",
        "lat": 16.430317,
        "lng": 102.846098,
    },
    {
        "id": "kk_justice_djop_kk",
        "name": "สถานพินิจและคุ้มครองเด็กและเยาวชนจังหวัดขอนแก่น",
        "name_en": "ต.บ้านเป็ด อ.เมืองขอนแก่น",
        "place_type": "government",
        "lat": 16.473358,
        "lng": 102.801203,
    },
]


def main() -> None:
    existing = [
        p for p in json.loads(POIS_JSON.read_text(encoding="utf-8"))
        if not str(p.get("id", "")).startswith("kk_justice_")
    ]
    combined = existing + JUSTICE_AGENCIES
    combined.sort(key=lambda x: (x["place_type"], x["name"], x["id"]))
    POIS_JSON.write_text(
        json.dumps(combined, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"[done] Merged {len(JUSTICE_AGENCIES)} Khon Kaen justice agencies -> total POIs: {len(combined)}")


if __name__ == "__main__":
    main()
