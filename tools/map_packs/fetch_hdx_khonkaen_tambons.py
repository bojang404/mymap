#!/usr/bin/env python3
"""Download HDX COD-AB Thailand admin boundaries GeoJSON and extract all Khon Kaen Tambons & Amphoes."""

from __future__ import annotations

import json
import shutil
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

COD_AB_GEOJSON_ZIP_URL = (
    "https://data.humdata.org/dataset/d24bdc45-eb4c-4e3d-8b16-44db02667c27/"
    "resource/e31869f3-bc0a-4635-b70a-6f93ef12cbce/download/tha_admin_boundaries.geojson.zip"
)

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_ZIP = REPO_ROOT / "tools" / "map_packs" / ".cache" / "tha_admin_boundaries.geojson.zip"
PLACES_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json"


def download_if_missing(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"[cache] Using {dest} ({dest.stat().st_size / (1024 * 1024):.2f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(".zip.part")
    print(f"[download] Fetching {url} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "osm-pinmap/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp, tmp.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 1024)
    tmp.replace(dest)
    print(f"[download] Saved {dest} ({dest.stat().st_size / (1024 * 1024):.2f} MB)")


def polygon_centroid(geom: dict[str, Any] | None) -> tuple[float, float] | None:
    if not geom:
        return None
    gtype = geom.get("type")
    coords = geom.get("coordinates")
    if not coords:
        return None
    pts: list[list[float]] = []
    if gtype == "Polygon" and coords[0]:
        pts = coords[0]
    elif gtype == "MultiPolygon":
        # Pick largest outer ring for accurate centroid
        best_ring: list[list[float]] = []
        for poly in coords:
            if poly and poly[0] and len(poly[0]) > len(best_ring):
                best_ring = poly[0]
        pts = best_ring
    if not pts:
        return None
    lon = sum(p[0] for p in pts) / len(pts)
    lat = sum(p[1] for p in pts) / len(pts)
    return float(lon), float(lat)


def pick_prop(props: dict[str, Any], candidates: list[str]) -> str:
    lower_map = {k.lower(): v for k, v in props.items()}
    for c in candidates:
        val = lower_map.get(c.lower())
        if val is not None and str(val).strip():
            return str(val).strip()
    return ""


def main() -> None:
    download_if_missing(COD_AB_GEOJSON_ZIP_URL, CACHE_ZIP)

    existing: list[dict[str, Any]] = []
    if PLACES_JSON.exists():
        existing = [
            p for p in json.loads(PLACES_JSON.read_text(encoding="utf-8"))
            if not str(p.get("id", "")).startswith("tambon_")
        ]

    tambons: list[dict[str, Any]] = []
    with zipfile.ZipFile(CACHE_ZIP, "r") as zf:
        adm3_files = [
            n for n in zf.namelist()
            if n.lower().endswith(".geojson") and ("admin3" in n.lower() or "adm3" in n.lower())
        ]
        if not adm3_files:
            raise SystemExit(f"No ADM3 geojson found in zip. Entries: {zf.namelist()}")
        print(f"[parse] Reading {adm3_files[0]} ...")
        with zf.open(adm3_files[0]) as f:
            data = json.load(f)

    for idx, feat in enumerate(data.get("features", [])):
        props = feat.get("properties") or {}
        adm1_pcode = pick_prop(props, ["adm1_pcode"])
        adm1_th = pick_prop(props, ["adm1_th", "adm1_name_th"])
        adm1_en = pick_prop(props, ["adm1_en", "adm1_name"])
        if not (
            adm1_pcode == "TH40"
            or "ขอนแก่น" in adm1_th
            or "khon kaen" in adm1_en.lower()
        ):
            continue

        pt = polygon_centroid(feat.get("geometry"))
        if pt is None:
            continue
        lon, lat = pt

        adm3_th = pick_prop(props, ["adm3_th", "adm3_name_th"])
        adm3_en = pick_prop(props, ["adm3_en", "adm3_name"])
        adm2_th = pick_prop(props, ["adm2_th", "adm2_name_th"])
        adm2_en = pick_prop(props, ["adm2_en", "adm2_name"])
        adm3_pcode = pick_prop(props, ["adm3_pcode"]) or f"kk_{idx}"

        name_th = f"ต.{adm3_th}" + (f" (อ.{adm2_th})" if adm2_th else "")
        name_en = f"{adm3_en}, {adm2_en}".strip(", ")

        tambons.append({
            "id": f"tambon_{adm3_pcode}",
            "name": name_th,
            "name_en": name_en,
            "place_type": "subdistrict",
            "lat": round(lat, 6),
            "lng": round(lon, 6),
        })

    combined = tambons + existing
    combined.sort(key=lambda x: (x["name"], x["id"]))
    PLACES_JSON.write_text(
        json.dumps(combined, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    print(f"[done] Added {len(tambons)} Khon Kaen Tambons -> total {len(combined)} places ({PLACES_JSON.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    main()
