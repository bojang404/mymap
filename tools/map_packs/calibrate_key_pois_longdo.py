#!/usr/bin/env python3
"""Calibrate key Khon Kaen 8-district POIs (`government`, `justice`, `hospital`,
`school`, `fuel`, `temple`, `market`) and `th_justice_agencies.json` against
Longdo Map Search API, snapping coordinates where a high-confidence Thai name
match shows drift between 20m and 1,500m.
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

# 8 core districts bounding box
KK8_S, KK8_W, KK8_N, KK8_E = 15.58, 102.25, 16.22, 102.98
KEY_CATS = {"government", "justice", "hospital", "school", "fuel", "temple", "market"}
STRIP_RE = re.compile(r"[\s\-\.\(\)（）]+")


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (
        math.sin(dlat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def norm_name(s: str) -> str:
    return STRIP_RE.sub("", s.strip().lower())


def is_strong_match(a: str, b: str) -> bool:
    na, nb = norm_name(a), norm_name(b)
    if len(na) < 4 or len(nb) < 4:
        return False
    return na == nb or na in nb or nb in na


def longdo_search(keyword: str, lat: float, lon: float, span: str = "3km") -> list[dict[str, Any]]:
    params = urllib.parse.urlencode({
        "key": LONGDO_KEY,
        "keyword": keyword,
        "lat": f"{lat:.5f}",
        "lon": f"{lon:.5f}",
        "span": span,
        "limit": 3,
    })
    url = f"{LONGDO_SEARCH_URL}?{params}"
    req = urllib.request.Request(url, headers={"User-Agent": "MyMapCalibrator/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        return data.get("data") or []
    except Exception:
        return []


def calibrate_item(item: dict[str, Any], max_drift_m: float = 1500.0) -> tuple[bool, float]:
    name = str(item.get("name") or "").strip()
    if len(name) < 4:
        return False, 0.0
    lat, lng = float(item["lat"]), float(item["lng"])
    results = longdo_search(name, lat, lng, span="3km")
    best: tuple[float, float, float] | None = None
    for r in results:
        rname = str(r.get("name") or "").strip()
        rlat = r.get("lat")
        rlon = r.get("lon")
        if not rname or rlat is None or rlon is None:
            continue
        if not is_strong_match(name, rname):
            continue
        d = haversine_m(lat, lng, float(rlat), float(rlon))
        if 20.0 <= d <= max_drift_m:
            if best is None or d < best[2]:
                best = (float(rlat), float(rlon), d)
    if best is not None:
        item["lat"] = round(best[0], 6)
        item["lng"] = round(best[1], 6)
        return True, best[2]
    return False, 0.0


def main() -> None:
    pois: list[dict[str, Any]] = json.loads(POIS_PATH.read_text(encoding="utf-8"))
    justice: list[dict[str, Any]] = json.loads(JUSTICE_PATH.read_text(encoding="utf-8"))

    poi_targets = [
        item for item in pois
        if KK8_S <= float(item["lat"]) <= KK8_N
        and KK8_W <= float(item["lng"]) <= KK8_E
        and item.get("place_type") in KEY_CATS
    ]
    print(f"[calibrate] Checking {len(poi_targets)} key 8-district POIs + {len(justice)} justice agencies against Longdo Map ...")

    poi_fixed = 0
    poi_drifts: list[tuple[str, float]] = []
    justice_fixed = 0

    with ThreadPoolExecutor(max_workers=14) as pool:
        p_futs = {pool.submit(calibrate_item, it): it for it in poi_targets}
        j_futs = {pool.submit(calibrate_item, it): it for it in justice}
        for f in as_completed(p_futs):
            ok, dist = f.result()
            if ok:
                poi_fixed += 1
                poi_drifts.append((p_futs[f]["name"], dist))
        for f in as_completed(j_futs):
            ok, dist = f.result()
            if ok:
                justice_fixed += 1

    poi_drifts.sort(key=lambda x: -x[1])
    print(f"[done] Calibrated {poi_fixed}/{len(poi_targets)} 8-district POIs and {justice_fixed}/{len(justice)} justice agencies")
    for name, dist in poi_drifts[:15]:
        print(f"  - {name}: moved {dist:.0f}m")

    POIS_PATH.write_text(json.dumps(pois, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    JUSTICE_PATH.write_text(json.dumps(justice, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")


if __name__ == "__main__":
    main()
