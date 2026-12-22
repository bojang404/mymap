#!/usr/bin/env python3
"""Build a compact gzipped offline road routing graph for the 8 core Khon Kaen districts.

Fetches drivable OSM highways via Overpass API (cached locally), contracts non-junction
degree-2 nodes into road edges, applies main-highway speed/preference weights, and
writes `assets/map_packs/kk_8districts_roads.json.gz`.
"""

from __future__ import annotations

import argparse
import gzip
import json
import math
import urllib.parse
import urllib.request
from collections import Counter
from pathlib import Path
from typing import Any

AREAS: dict[str, tuple[float, float, float, float, Path]] = {
    "kk_8districts": (
        15.58,
        102.25,
        16.22,
        102.98,
        Path(__file__).resolve().parents[2] / "assets" / "map_packs" / "kk_8districts_roads.json.gz",
    ),
    "kk_province": (
        15.55,
        101.70,
        17.15,
        103.20,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "kk_province_roads.json.gz",
    ),
    "th_northeast": (
        14.10,
        100.80,
        18.50,
        105.70,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "th_northeast_roads.json.gz",
    ),
    "th_north": (
        15.00,
        97.30,
        20.50,
        101.40,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "th_north_roads.json.gz",
    ),
    "th_central": (
        13.30,
        99.40,
        16.20,
        101.55,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "th_central_roads.json.gz",
    ),
    "th_east": (
        11.55,
        100.80,
        14.35,
        102.95,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "th_east_roads.json.gz",
    ),
    "th_west": (
        10.95,
        98.15,
        17.55,
        100.25,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "th_west_roads.json.gz",
    ),
    "th_south": (
        5.60,
        98.10,
        11.10,
        102.15,
        Path(__file__).resolve().parents[2] / "build_map_packs" / "th_south_roads.json.gz",
    ),
}

REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_DIR = REPO_ROOT / "tools" / "map_packs" / ".cache"

OVERPASS_URLS = [
    "https://overpass.private.coffee/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
    "https://overpass-api.de/api/interpreter",
]

# (speed_kmh, cost_multiplier) — lower multiplier = strongly preferred by A*
HIGHWAY_PROFILE: dict[str, tuple[float, float]] = {
    "motorway": (90.0, 0.72),
    "motorway_link": (60.0, 0.85),
    "trunk": (85.0, 0.75),
    "trunk_link": (55.0, 0.85),
    "primary": (75.0, 0.82),
    "primary_link": (50.0, 0.90),
    "secondary": (65.0, 0.92),
    "secondary_link": (45.0, 0.98),
    "tertiary": (52.0, 1.00),
    "tertiary_link": (40.0, 1.05),
    "unclassified": (38.0, 1.20),
    "residential": (28.0, 1.35),
}


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (
        math.sin(dlat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def fetch_overpass(area: str, south: float, west: float, north: float, east: float) -> dict[str, Any]:
    cache_json = CACHE_DIR / f"{area}_roads_overpass.json"
    if cache_json.exists() and cache_json.stat().st_size > 1000:
        print(f"[cache] Using {cache_json} ({cache_json.stat().st_size / (1024 * 1024):.2f} MB)")
        return json.loads(cache_json.read_text(encoding="utf-8"))

    if area.startswith("th_"):
        hw_keys = [
            "motorway",
            "motorway_link",
            "trunk",
            "trunk_link",
            "primary",
            "primary_link",
            "secondary",
            "secondary_link",
            "tertiary",
            "tertiary_link",
        ]
    else:
        hw_keys = list(HIGHWAY_PROFILE.keys())
    hw_regex = "^(" + "|".join(hw_keys) + ")$"
    query = (
        f"[out:json][timeout:180];"
        f'way["highway"~"{hw_regex}"]({south},{west},{north},{east});'
        f"out body;>;out skel qt;"
    )
    print(f"[overpass] Fetching drivable roads for {area} ({south},{west},{north},{east}) ...")
    body = urllib.parse.urlencode({"data": query}).encode("utf-8")
    parsed: dict[str, Any] | None = None
    last_err: Exception | None = None
    for url in OVERPASS_URLS:
        print(f"[overpass] Trying {url} ...")
        req = urllib.request.Request(
            url,
            data=body,
            headers={"User-Agent": "MyMapOfflineRouter/1.0", "Content-Type": "application/x-www-form-urlencoded"},
        )
        try:
            with urllib.request.urlopen(req, timeout=180) as resp:
                raw = resp.read()
            if len(raw) < 1000:
                raise ValueError(f"Empty/tiny response ({len(raw)} bytes)")
            parsed = json.loads(raw.decode("utf-8"))
            cache_json.parent.mkdir(parents=True, exist_ok=True)
            cache_json.write_bytes(raw)
            print(f"[overpass] Saved {cache_json} ({len(raw) / (1024 * 1024):.2f} MB)")
            break
        except Exception as exc:
            print(f"[overpass] Failed on {url}: {exc}")
            last_err = exc
    if parsed is None:
        raise RuntimeError(f"All Overpass mirrors failed: {last_err}")
    return parsed


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--area", choices=list(AREAS.keys()), default="kk_8districts")
    args = parser.parse_args()
    south, west, north, east, output_gz = AREAS[args.area]
    data = fetch_overpass(args.area, south, west, north, east)
    elements = data.get("elements", [])

    osm_nodes: dict[int, tuple[float, float]] = {}
    osm_ways: list[dict[str, Any]] = []
    for el in elements:
        t = el.get("type")
        if t == "node":
            osm_nodes[int(el["id"])] = (float(el["lat"]), float(el["lon"]))
        elif t == "way":
            tags = el.get("tags") or {}
            hw = str(tags.get("highway") or "").strip().lower()
            if hw in HIGHWAY_PROFILE and len(el.get("nodes") or []) >= 2:
                osm_ways.append(el)

    # Count node usage across ways to identify true junctions + endpoints
    node_usage: Counter[int] = Counter()
    for w in osm_ways:
        nds = w["nodes"]
        node_usage[nds[0]] += 2  # force endpoints to be graph nodes
        node_usage[nds[-1]] += 2
        for nid in nds[1:-1]:
            node_usage[nid] += 1

    junction_ids: dict[int, int] = {}
    nodes_out: list[list[int]] = []  # [lat_e5, lon_e5]

    def get_jidx(osm_nid: int) -> int:
        idx = junction_ids.get(osm_nid)
        if idx is not None:
            return idx
        lat, lon = osm_nodes[osm_nid]
        idx = len(nodes_out)
        junction_ids[osm_nid] = idx
        nodes_out.append([round(lat * 1e5), round(lon * 1e5)])
        return idx

    road_names: list[str] = [""]
    road_name_idx: dict[str, int] = {"": 0}
    road_refs: list[str] = [""]
    road_ref_idx: dict[str, int] = {"": 0}

    def get_name_id(s: str) -> int:
        if s not in road_name_idx:
            road_name_idx[s] = len(road_names)
            road_names.append(s)
        return road_name_idx[s]

    def get_ref_id(s: str) -> int:
        if s not in road_ref_idx:
            road_ref_idx[s] = len(road_refs)
            road_refs.append(s)
        return road_ref_idx[s]

    # Edges: [u, v, dist_m, dur_ds (deciseconds), cost_ds, name_id, ref_id, oneway (0=both, 1=u->v), shape_flat_e5]
    # shape_flat_e5 only stores intermediate points (between u and v), sampled if very dense.
    edges_out: list[list[Any]] = []

    for w in osm_ways:
        tags = w.get("tags") or {}
        hw = str(tags.get("highway") or "").strip().lower()
        speed_kmh, cost_mult = HIGHWAY_PROFILE[hw]
        speed_mps = speed_kmh / 3.6
        name = str(tags.get("name:th") or tags.get("name") or "").strip()
        ref = str(tags.get("ref") or "").strip()
        oneway_tag = str(tags.get("oneway") or "").strip().lower()
        oneway = 1 if oneway_tag in ("yes", "1", "true") else (-1 if oneway_tag == "-1" else 0)

        name_id = get_name_id(name)
        ref_id = get_ref_id(ref)

        nds = [nid for nid in w["nodes"] if nid in osm_nodes]
        if len(nds) < 2:
            continue

        # Split way at every junction node (node_usage >= 2)
        seg_start = 0
        for i in range(1, len(nds)):
            if i == len(nds) - 1 or node_usage[nds[i]] >= 2:
                seg = nds[seg_start : i + 1]
                seg_start = i
                if len(seg) < 2 or seg[0] == seg[-1]:
                    continue

                dist_m = 0.0
                for k in range(len(seg) - 1):
                    a = osm_nodes[seg[k]]
                    b = osm_nodes[seg[k + 1]]
                    dist_m += haversine_m(a[0], a[1], b[0], b[1])
                if dist_m < 1.0:
                    continue

                dur_s = dist_m / speed_mps
                cost_s = dur_s * cost_mult

                # Keep intermediate shape points (thinning points closer than ~25m for compact size)
                shape: list[int] = []
                if len(seg) > 2:
                    prev = osm_nodes[seg[0]]
                    for mid_id in seg[1:-1]:
                        cur = osm_nodes[mid_id]
                        if haversine_m(prev[0], prev[1], cur[0], cur[1]) >= 25.0:
                            shape.extend([round(cur[0] * 1e5), round(cur[1] * 1e5)])
                            prev = cur

                u = get_jidx(seg[0])
                v = get_jidx(seg[-1])
                if oneway == -1:
                    u, v = v, u
                    # reverse intermediate pairs
                    rev_shape: list[int] = []
                    for p_i in range(len(shape) - 2, -1, -2):
                        rev_shape.extend([shape[p_i], shape[p_i + 1]])
                    shape = rev_shape
                    ow_flag = 1
                else:
                    ow_flag = oneway

                edges_out.append([
                    u,
                    v,
                    round(dist_m),
                    max(1, round(dur_s * 10)),
                    max(1, round(cost_s * 10)),
                    name_id,
                    ref_id,
                    ow_flag,
                    shape,
                ])

    payload = {
        "bounds": [south, west, north, east],
        "names": road_names,
        "refs": road_refs,
        "nodes": nodes_out,
        "edges": edges_out,
    }

    output_gz.parent.mkdir(parents=True, exist_ok=True)
    raw_bytes = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    with gzip.open(output_gz, "wb", compresslevel=9) as gz:
        gz.write(raw_bytes)

    print(
        f"[done] Built {output_gz}: {len(nodes_out)} junctions, {len(edges_out)} edges, "
        f"{len(road_names)} names | raw={len(raw_bytes)/1024:.1f} KB, gzip={output_gz.stat().st_size/1024:.1f} KB"
    )


if __name__ == "__main__":
    main()
