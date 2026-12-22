#!/usr/bin/env python3
"""Build Smart Village HD offline satellite MBTiles packs (zoom 16..17, 600m radius
around villages) for:
  - kk_8districts -> build_map_packs/kk_8districts_satellite_hd.mbtiles
  - kk_province   -> build_map_packs/kk_province_satellite_hd.mbtiles

Reuses any already-downloaded tiles from existing MBTiles (resumable + zero duplicate downloads).
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import math
import re
import sqlite3
import time
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
PLACES_JSON = REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json"
OUT_DIR = REPO_ROOT / "build_map_packs"
TILE_URL = "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"

CORE_DISTRICTS = {"พล", "บ้านไผ่", "แวงน้อย", "แวงใหญ่", "ชนบท", "หนองสองห้อง", "เปือยน้อย", "โนนศิลา"}
RADIUS_M = 600.0
MIN_ZOOM = 16
MAX_ZOOM = 17


def deg2num(lat_deg: float, lon_deg: float, zoom: int) -> tuple[int, int]:
    lat_rad = math.radians(lat_deg)
    n = 1 << zoom
    xtile = int((lon_deg + 180.0) / 360.0 * n)
    ytile = int((1.0 - math.asinh(math.tan(lat_rad)) / math.pi) / 2.0 * n)
    return xtile, ytile


def collect_tiles(scope: str) -> tuple[list[tuple[int, int, int]], tuple[float, float, float, float]]:
    items = json.loads(PLACES_JSON.read_text(encoding="utf-8"))
    pts: list[tuple[float, float]] = []
    for it in items:
        pt = it.get("place_type", "")
        if scope == "kk_8districts":
            if pt != "moo_village":
                continue
            m = re.search(r"อ\.([^\s]+)", it.get("name", ""))
            if not m or m.group(1) not in CORE_DISTRICTS:
                continue
        else:
            if pt not in ("moo_village", "village", "town"):
                continue
        pts.append((float(it["lat"]), float(it["lng"])))

    dlat = RADIUS_M / 111000.0
    dlng = RADIUS_M / 107000.0
    tile_set: set[tuple[int, int, int]] = set()
    for z in range(MIN_ZOOM, MAX_ZOOM + 1):
        for lat, lng in pts:
            x0, y1 = deg2num(lat - dlat, lng - dlng, z)
            x1, y0 = deg2num(lat + dlat, lng + dlng, z)
            for x in range(min(x0, x1), max(x0, x1) + 1):
                for y in range(min(y0, y1), max(y0, y1) + 1):
                    tile_set.add((z, x, y))

    bounds = (102.25, 15.58, 102.98, 16.22) if scope == "kk_8districts" else (101.70, 15.55, 103.20, 17.15)
    return sorted(tile_set), bounds


def fetch_tile(args: tuple[int, int, int]) -> tuple[int, int, int, bytes | None]:
    z, x, y = args
    url = TILE_URL.format(z=z, y=y, x=x)
    req = urllib.request.Request(url, headers={"User-Agent": "MyMapSmartSatBuilder/1.0"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                data = resp.read()
                if len(data) > 400:
                    return (z, x, y, data)
        except Exception:
            time.sleep(0.35 * (attempt + 1))
    return (z, x, y, None)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scope", choices=["kk_8districts", "kk_province"], required=True)
    parser.add_argument("--workers", type=int, default=32)
    args = parser.parse_args()

    out_path = OUT_DIR / f"{args.scope}_satellite_hd.mbtiles"
    seed_path = OUT_DIR / "kk_8districts_satellite_hd.mbtiles"
    tiles, (west, south, east, north) = collect_tiles(args.scope)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(out_path))
    conn.execute("PRAGMA synchronous = OFF;")
    conn.execute("PRAGMA journal_mode = WAL;")
    conn.execute("CREATE TABLE IF NOT EXISTS metadata (name TEXT, value TEXT);")
    conn.execute(
        "CREATE TABLE IF NOT EXISTS tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);"
    )
    conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS tile_index ON tiles (zoom_level, tile_column, tile_row);")
    conn.execute("DELETE FROM metadata;")
    title = (
        "Khon Kaen 8 Districts Smart Village HD Satellite (z16-z17)"
        if args.scope == "kk_8districts"
        else "Khon Kaen Province Smart Village HD Satellite (z16-z17)"
    )
    conn.executemany(
        "INSERT INTO metadata (name, value) VALUES (?, ?);",
        [
            ("name", title),
            ("type", "baselayer"),
            ("version", "1.0"),
            ("description", f"{title}, 600m radius around villages"),
            ("format", "jpg"),
            ("bounds", f"{west},{south},{east},{north}"),
            ("center", f"{(west+east)/2:.4f},{(south+north)/2:.4f},16"),
            ("minzoom", str(MIN_ZOOM)),
            ("maxzoom", str(MAX_ZOOM)),
            ("attribution", "Esri, Maxar, Earthstar Geographics"),
        ],
    )
    conn.commit()

    # Reuse tiles from kk_8districts_satellite_hd.mbtiles when building kk_province
    if args.scope == "kk_province" and seed_path.exists() and seed_path != out_path:
        print(f"[reuse] Copying existing tiles from {seed_path.name} ...")
        conn.execute(f"ATTACH DATABASE '{seed_path.as_posix()}' AS seed_db;")
        conn.execute("INSERT OR IGNORE INTO tiles SELECT * FROM seed_db.tiles;")
        conn.commit()
        conn.execute("DETACH DATABASE seed_db;")

    # Skip any tiles already present in out_path
    existing: set[tuple[int, int, int]] = set()
    for z, x, tms_y in conn.execute("SELECT zoom_level, tile_column, tile_row FROM tiles;"):
        y = (1 << z) - 1 - tms_y
        existing.add((z, x, y))

    todo = [t for t in tiles if t not in existing]
    print(f"[plan] scope={args.scope} | total={len(tiles)} | cached={len(existing)} | to_download={len(todo)}")

    ok = 0
    failed = 0
    batch: list[tuple[int, int, int, bytes]] = []
    t0 = time.time()

    if todo:
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
            for idx, (z, x, y, data) in enumerate(ex.map(fetch_tile, todo), 1):
                if data is not None:
                    tms_y = (1 << z) - 1 - y
                    batch.append((z, x, tms_y, data))
                    ok += 1
                else:
                    failed += 1
                if len(batch) >= 300:
                    conn.executemany(
                        "INSERT OR REPLACE INTO tiles (zoom_level, tile_column, tile_row, tile_data) VALUES (?, ?, ?, ?);",
                        batch,
                    )
                    conn.commit()
                    batch.clear()
                if idx % 2000 == 0 or idx == len(todo):
                    elapsed = time.time() - t0
                    rate = idx / max(elapsed, 0.1)
                    print(f"[progress] {idx}/{len(todo)} ok={ok} fail={failed} ({elapsed:.1f}s, {rate:.0f} tiles/s)")

        if batch:
            conn.executemany(
                "INSERT OR REPLACE INTO tiles (zoom_level, tile_column, tile_row, tile_data) VALUES (?, ?, ?, ?);",
                batch,
            )
            conn.commit()

    conn.execute("PRAGMA wal_checkpoint(TRUNCATE);")
    conn.execute("PRAGMA journal_mode = DELETE;")
    total_saved = conn.execute("SELECT COUNT(*) FROM tiles;").fetchone()[0]
    conn.close()
    size_mb = out_path.stat().st_size / (1024 * 1024)
    print(f"[done] Built {out_path.name}: {size_mb:.2f} MB (tiles={total_saved}, failed={failed})")


if __name__ == "__main__":
    main()
