#!/usr/bin/env python3
"""Merge structured 8-district Khon Kaen moo villages JSON into assets/map_packs/khonkaen_places.json."""

from __future__ import annotations

import json
import sys
from pathlib import Path

SRC_DEFAULT = Path(r"d:\Project\court-pin-map\data\khonkaen.json")
DST = Path(__file__).resolve().parents[2] / "assets" / "map_packs" / "khonkaen_places.json"


def main() -> None:
    src_path = Path(sys.argv[1]) if len(sys.argv) > 1 else SRC_DEFAULT
    src = json.loads(src_path.read_text(encoding="utf-8"))
    existing = [
        p for p in json.loads(DST.read_text(encoding="utf-8"))
        if not str(p.get("id", "")).startswith("kk8_moo_")
    ]

    added = []
    for i, x in enumerate(src):
        lat = x.get("lat")
        lon = x.get("lon")
        if lat is None or lon is None:
            continue
        m = str(x.get("m") or "").strip()
        moo = str(x.get("moo") or "").strip()
        t = str(x.get("t") or "").strip()
        a = str(x.get("a") or "").strip()
        if not m:
            continue
        added.append({
            "id": f"kk8_moo_{i}",
            "name": f"บ้าน{m} ม.{moo} ต.{t} อ.{a}",
            "name_en": f"หมู่ {moo} {m} {t} {a}",
            "place_type": "moo_village",
            "lat": round(float(lat), 6),
            "lng": round(float(lon), 6),
        })

    combined = added + existing
    DST.write_text(json.dumps(combined, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"[done] Merged {len(added)} Khon Kaen 8-district moo villages -> total {len(combined)} places ({DST.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    main()
