#!/usr/bin/env python3
"""Export all 77 Thai provinces (code, Thai/English name, region, bbox) from
cached HDX COD-AB `tha_admin_boundaries.geojson.zip` (`tha_admin1.geojson`).
"""

from __future__ import annotations

import json
import zipfile
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
ADMIN_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "tha_admin_boundaries.geojson.zip"
OUT_JSON = REPO_ROOT / "tools" / "map_packs" / ".cache" / "th_77_provinces.json"

REGION_PCODES: dict[str, set[str]] = {
    "th_northeast": {
        "TH30", "TH31", "TH32", "TH33", "TH34", "TH35", "TH36", "TH37", "TH38", "TH39",
        "TH40", "TH41", "TH42", "TH43", "TH44", "TH45", "TH46", "TH47", "TH48", "TH49",
    },
    "th_north": {
        "TH50", "TH51", "TH52", "TH53", "TH54", "TH55", "TH56", "TH57", "TH58",
        "TH60", "TH61", "TH62", "TH64", "TH65", "TH66", "TH67",
    },
    "th_central": {
        "TH10", "TH11", "TH12", "TH13", "TH14", "TH15", "TH16", "TH17", "TH18", "TH19",
        "TH26", "TH72", "TH73", "TH74", "TH75",
    },
    "th_east": {
        "TH20", "TH21", "TH22", "TH23", "TH24", "TH25", "TH27",
    },
    "th_west": {
        "TH63", "TH70", "TH71", "TH76", "TH77",
    },
    "th_south": {
        "TH80", "TH81", "TH82", "TH83", "TH84", "TH85", "TH86",
        "TH90", "TH91", "TH92", "TH93", "TH94", "TH95", "TH96",
    },
}

PCODE_TO_REGION: dict[str, str] = {
    code: reg for reg, codes in REGION_PCODES.items() for code in codes
}

BBOX_PAD_DEG = 0.03


def compute_bbox(geom: dict[str, Any]) -> tuple[float, float, float, float]:
    min_lon = 180.0
    max_lon = -180.0
    min_lat = 90.0
    max_lat = -90.0

    def walk(coords: Any) -> None:
        nonlocal min_lon, max_lon, min_lat, max_lat
        if not coords:
            return
        if isinstance(coords[0], (int, float)):
            lon, lat = float(coords[0]), float(coords[1])
            if lon < min_lon:
                min_lon = lon
            if lon > max_lon:
                max_lon = lon
            if lat < min_lat:
                min_lat = lat
            if lat > max_lat:
                max_lat = lat
        else:
            for item in coords:
                walk(item)

    walk(geom.get("coordinates"))
    return (
        round(min_lat - BBOX_PAD_DEG, 4),
        round(min_lon - BBOX_PAD_DEG, 4),
        round(max_lat + BBOX_PAD_DEG, 4),
        round(max_lon + BBOX_PAD_DEG, 4),
    )


def main() -> None:
    with zipfile.ZipFile(ADMIN_ZIP, "r") as zf:
        a1 = json.loads(zf.read("tha_admin1.geojson").decode("utf-8"))

    provinces: list[dict[str, Any]] = []
    for feat in a1.get("features", []):
        props = feat.get("properties") or {}
        pcode = str(props.get("adm1_srcid") or "").strip().upper()
        name_en = str(props.get("adm1_name") or "").strip()
        name_th = str(props.get("adm1_name1") or name_en).strip()
        region = PCODE_TO_REGION.get(pcode, "th_central")
        south, west, north, east = compute_bbox(feat.get("geometry") or {})
        file_name = (
            "kk_province_roads.json.gz"
            if pcode == "TH40"
            else f"th_prov_{pcode.lower()}_roads.json.gz"
        )
        provinces.append({
            "pcode": pcode,
            "region": region,
            "name_th": name_th,
            "name_en": name_en,
            "file_name": file_name,
            "bounds": [south, west, north, east],
        })

    provinces.sort(key=lambda x: (x["region"], x["name_th"]))
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(provinces, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"[done] Exported {len(provinces)} provinces to {OUT_JSON}")


if __name__ == "__main__":
    main()
