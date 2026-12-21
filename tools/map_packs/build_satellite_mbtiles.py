#!/usr/bin/env python3
"""Build an offline raster satellite MBTiles pack for the 8 core Khon Kaen districts.

Downloads Esri World Imagery JPEG tiles (zoom 10..15) covering:
  south=15.58, west=102.25, north=16.22, east=102.98
and stores them in standard MBTiles (TMS y-flipped) SQLite format at:
  build_map_packs/kk_8districts_satellite.mbtiles
"""

from __future__ import annotations

import concurrent.futures
import math
import sqlite3
import time
import urllib.request
from pathlib import Path

SOUTH, WEST, NORTH, EAST = 15.58, 102.25, 16.22, 102.98
MIN_ZOOM = 10
MAX_ZOOM = 15
TILE_URL = "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"

REPO_ROOT = Path(__file__).resolve().parents[2]
OUTPUT_MBTILES = REPO_ROOT / "build_map_packs" / "kk_8districts_satellite.mbtiles"


def deg2num(lat_deg: float, lon_deg: float, zoom: int) -> tuple[int, int]:
    lat_rad = math.radians(lat_deg)
    n = 1 << zoom
    xtile = int((lon_deg + 180.0) / 360.0 * n)
    ytile = int((1.0 - math.asinh(math.tan(lat_rad)) / math.pi) / 2.0 * n)
    return xtile, ytile


def fetch_tile(args: tuple[int, int, int]) -> tuple[int, int, int, bytes | None]:
    z, x, y = args
    url = TILE_URL.format(z=z, y=y, x=x)
    req = urllib.request.Request(url, headers={"User-Agent": "MyMapSatellitePackBuilder/1.0"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                data = resp.read()
                if len(data) > 500:
                    return (z, x, y, data)
        except Exception:
            time.sleep(0.4 * (attempt + 1))
    return (z, x, y, None)


def main() -> None:
    tiles: list[tuple[int, int, int]] = []
    for z in range(MIN_ZOOM, MAX_ZOOM + 1):
        x0, y0 = deg2num(NORTH, WEST, z)
        x1, y1 = deg2num(SOUTH, EAST, z)
        for x in range(min(x0, x1), max(x0, x1) + 1):
            for y in range(min(y0, y1), max(y0, y1) + 1):
                tiles.append((z, x, y))

    print(f"[plan] {len(tiles)} satellite tiles (z{MIN_ZOOM}..z{MAX_ZOOM}) -> {OUTPUT_MBTILES}")
    OUTPUT_MBTILES.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = OUTPUT_MBTILES.with_suffix(".mbtiles.part")
    if tmp_path.exists():
        tmp_path.unlink()

    conn = sqlite3.connect(str(tmp_path))
    conn.execute("PRAGMA synchronous = OFF;")
    conn.execute("PRAGMA journal_mode = MEMORY;")
    conn.execute("CREATE TABLE metadata (name TEXT, value TEXT);")
    conn.execute(
        "CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB);"
    )
    conn.execute("CREATE UNIQUE INDEX tile_index ON tiles (zoom_level, tile_column, tile_row);")
    conn.executemany(
        "INSERT INTO metadata (name, value) VALUES (?, ?);",
        [
            ("name", "Khon Kaen 8 Districts Satellite"),
            ("type", "baselayer"),
            ("version", "1.0"),
            ("description", "Offline Esri World Imagery z10-z15 for 8 core districts of Khon Kaen"),
            ("format", "jpg"),
            ("bounds", f"{WEST},{SOUTH},{EAST},{NORTH}"),
            ("center", "102.615,15.90,12"),
            ("minzoom", str(MIN_ZOOM)),
            ("maxzoom", str(MAX_ZOOM)),
            ("attribution", "Esri, Maxar, Earthstar Geographics"),
        ],
    )
    conn.commit()

    ok = 0
    failed = 0
    batch: list[tuple[int, int, int, bytes]] = []
    t0 = time.time()

    with concurrent.futures.ThreadPoolExecutor(max_workers=20) as ex:
        for idx, (z, x, y, data) in enumerate(ex.map(fetch_tile, tiles), 1):
            if data is not None:
                # MBTiles uses TMS row numbering (flipped Y)
                tms_y = (1 << z) - 1 - y
                batch.append((z, x, tms_y, data))
                ok += 1
            else:
                failed += 1
            if len(batch) >= 200:
                conn.executemany(
                    "INSERT OR REPLACE INTO tiles (zoom_level, tile_column, tile_row, tile_data) VALUES (?, ?, ?, ?);",
                    batch,
                )
                conn.commit()
                batch.clear()
            if idx % 500 == 0 or idx == len(tiles):
                elapsed = time.time() - t0
                print(f"[progress] {idx}/{len(tiles)} ok={ok} fail={failed} ({elapsed:.1f}s)")

    if batch:
        conn.executemany(
            "INSERT OR REPLACE INTO tiles (zoom_level, tile_column, tile_row, tile_data) VALUES (?, ?, ?, ?);",
            batch,
        )
        conn.commit()

    conn.close()
    if OUTPUT_MBTILES.exists():
        OUTPUT_MBTILES.unlink()
    tmp_path.replace(OUTPUT_MBTILES)
    size_mb = OUTPUT_MBTILES.stat().st_size / (1024 * 1024)
    print(f"[done] Built {OUTPUT_MBTILES} ({size_mb:.2f} MB, tiles={ok}, failed={failed})")


if __name__ == "__main__":
    main()
