#!/usr/bin/env python3
"""Resumable Longdo Map reverse-geocode cache for map pack JSON files.

Uses Longdo's batch reverse-geocoding endpoint
(``/map/services/addresses``, up to 100 coordinate pairs per request) and
stores every per-coordinate result (``road``, ``province``, ``district``,
``subdistrict``, ``postcode``, ``geocode``) in a local SQLite cache so an
interrupted run can resume without re-querying.

Longdo's free plan allows 60 requests/minute and 5,000 requests/day; this
script paces batch requests at ~1 request/second by default. API key is read
from ``--key`` or ``LONGDO_API_KEY``; never hardcode it in the repository.

Usage:
    set LONGDO_API_KEY=...
    python tools/map_packs/fetch_longdo_reverse_cache.py
    python tools/map_packs/fetch_longdo_reverse_cache.py --cache path\\to\\cache.sqlite
"""

from __future__ import annotations

import argparse
import json
import os
import sqlite3
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_FILES = (
    REPO_ROOT / "assets" / "map_packs" / "khonkaen_places.json",
    REPO_ROOT / "assets" / "map_packs" / "khonkaen_pois.json",
    REPO_ROOT / "assets" / "map_packs" / "th_justice_agencies.json",
)
DEFAULT_CACHE = Path(
    os.environ.get("TEMP", os.environ.get("TMP", "/tmp"))
) / "opencode" / "longdo_reverse_cache.sqlite"
BATCH_ENDPOINT = "https://api.longdo.com/map/services/addresses"


def coord_key(lat: float, lng: float) -> str:
    # JSON coordinates use 6 decimal places (~0.1 m); keep extra precision safe.
    return f"{lat:.6f},{lng:.6f}"


def open_cache(path: Path) -> sqlite3.Connection:
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(path), timeout=30)
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS reverse_cache (
            coord TEXT PRIMARY KEY,
            road TEXT,
            province TEXT,
            district TEXT,
            subdistrict TEXT,
            postcode TEXT,
            geocode TEXT,
            raw_json TEXT,
            fetched_at TEXT DEFAULT CURRENT_TIMESTAMP
        )
        """
    )
    conn.commit()
    return conn


def collect_targets(files: tuple[Path, ...]) -> list[tuple[str, float, float]]:
    seen: dict[str, tuple[str, float, float]] = {}
    for path in files:
        data = json.loads(path.read_text(encoding="utf-8"))
        for item in data:
            lat = float(item["lat"])
            lng = float(item["lng"])
            key = coord_key(lat, lng)
            if key not in seen:
                seen[key] = (key, lat, lng)
    return list(seen.values())


def fetch_batch(batch: list[tuple[str, float, float]], key: str, timeout: float) -> list[dict]:
    params: list[tuple[str, str]] = []
    for _, lat, lng in batch:
        params.append(("lat[]", f"{lat:.6f}"))
        params.append(("lon[]", f"{lng:.6f}"))
    params.extend((("locale", "th"), ("key", key)))
    url = f"{BATCH_ENDPOINT}?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(
        url, headers={"User-Agent": "MyMapEnrich/1.0", "Accept": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read().decode("utf-8", "replace")
    data = json.loads(raw)
    if not isinstance(data, list) or len(data) != len(batch):
        got = len(data) if isinstance(data, list) else type(data).__name__
        raise ValueError(f"unexpected batch response length {got} != {len(batch)}")
    return data


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--key", default=os.environ.get("LONGDO_API_KEY", ""))
    parser.add_argument("--cache", type=Path, default=DEFAULT_CACHE)
    parser.add_argument("--batch-size", type=int, default=100)
    parser.add_argument("--pause", type=float, default=1.05, help="pause between batch requests (60 req/min)")
    parser.add_argument("--timeout", type=float, default=20.0)
    parser.add_argument("--max-retries", type=int, default=5)
    parser.add_argument("--limit", type=int, default=0, help="stop after N new batches (0 = all)")
    parser.add_argument("--files", nargs="*", type=Path, default=list(DEFAULT_FILES))
    args = parser.parse_args()

    api_key = args.key.strip()
    if not api_key:
        print("Missing Longdo API key (--key or LONGDO_API_KEY).", file=sys.stderr)
        return 2

    conn = open_cache(args.cache)
    targets = collect_targets(tuple(args.files))
    todo = [
        (k, lat, lng)
        for k, lat, lng in targets
        if conn.execute("SELECT 1 FROM reverse_cache WHERE coord = ?", (k,)).fetchone() is None
    ]
    print(f"targets={len(targets)} cached={len(targets) - len(todo)} todo={len(todo)}", flush=True)

    batch_size = max(1, min(100, args.batch_size))
    batches = [todo[i : i + batch_size] for i in range(0, len(todo), batch_size)]
    if args.limit:
        batches = batches[: args.limit]

    ok = 0
    failed = 0
    t0 = time.time()
    for idx, batch in enumerate(batches, 1):
        rows = None
        last_err = ""
        for attempt in range(1, args.max_retries + 1):
            try:
                rows = fetch_batch(batch, api_key, args.timeout)
                break
            except Exception as exc:  # noqa: BLE001 - network/API backoff loop
                last_err = f"{type(exc).__name__}: {exc}"
                time.sleep(min(30.0, 1.5 * attempt * attempt))
        if rows is None:
            failed += len(batch)
            print(f"[batch {idx}/{len(batches)}] ERROR {batch[0][0]}.. {last_err}", flush=True)
            time.sleep(2.0)
            continue

        records = []
        for (coord, _lat, _lng), item in zip(batch, rows):
            if not isinstance(item, dict):
                item = {}
            records.append(
                (
                    coord,
                    item.get("road"),
                    item.get("province"),
                    item.get("district"),
                    item.get("subdistrict"),
                    item.get("postcode"),
                    item.get("geocode"),
                    json.dumps(item, ensure_ascii=False),
                )
            )
        conn.executemany(
            """
            INSERT OR REPLACE INTO reverse_cache
                (coord, road, province, district, subdistrict, postcode, geocode, raw_json, fetched_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
            """,
            records,
        )
        conn.commit()
        ok += len(records)
        elapsed = time.time() - t0
        print(
            f"[batch {idx}/{len(batches)}] points={ok} failed={failed} "
            f"elapsed={elapsed:.0f}s",
            flush=True,
        )
        if idx < len(batches):
            time.sleep(args.pause)

    print(f"done points={ok} failed={failed} cache={args.cache}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
