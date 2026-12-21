#!/usr/bin/env python3
"""Batch-geocode Thai address CSV into a Flutter Drift HousePins CSV."""

from __future__ import annotations

import argparse
import csv
import json
import os
import sqlite3
import time
import urllib.parse
import urllib.request
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

OUTPUT_COLUMNS = [
    "id", "version", "house_no", "moo", "road_or_soi", "subdistrict",
    "district", "province", "zone_code", "ref_code", "lat", "lng",
    "gps_accuracy", "visit_status", "note", "photo_path", "photo_drive_id",
    "sync_status", "deleted_at", "updated_at", "geocode_status",
]


def init_cache(cache_path: Path) -> sqlite3.Connection:
    cache_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(cache_path))
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS geocode_cache (
            cache_key TEXT PRIMARY KEY,
            provider TEXT NOT NULL,
            lat REAL,
            lng REAL,
            display_name TEXT,
            raw_json TEXT,
            cached_at TEXT NOT NULL
        )
        """
    )
    conn.commit()
    return conn


def build_query(row: dict[str, str]) -> str:
    parts = []
    for key, prefix in [
        ("house_no", ""),
        ("moo", "หมู่ "),
        ("road_or_soi", ""),
        ("subdistrict", "ตำบล"),
        ("district", "อำเภอ"),
        ("province", "จังหวัด"),
    ]:
        val = (row.get(key) or "").strip()
        if not val and key == "province":
            val = "ขอนแก่น"
        if val:
            parts.append(f"{prefix}{val}")
    parts.append("ประเทศไทย")
    return " ".join(parts)


def http_get_json(url: str, headers: dict[str, str], timeout: float = 15.0) -> Any:
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def geocode_nominatim(query: str, user_agent: str) -> tuple[float | None, float | None, str, str]:
    qs = urllib.parse.urlencode({"q": query, "format": "jsonv2", "limit": "1", "countrycodes": "th"})
    data = http_get_json(f"https://nominatim.openstreetmap.org/search?{qs}", {"User-Agent": user_agent})
    if isinstance(data, list) and data:
        top = data[0]
        return float(top["lat"]), float(top["lon"]), str(top.get("display_name", "")), json.dumps(top, ensure_ascii=False)
    return None, None, "", "[]"


def geocode_longdo(query: str, api_key: str) -> tuple[float | None, float | None, str, str]:
    qs = urllib.parse.urlencode({"text": query, "key": api_key})
    data = http_get_json(f"https://api.longdo.com/map/services/address?{qs}", {"Accept": "application/json"})
    candidates = data.get("data") if isinstance(data, dict) else None
    if isinstance(candidates, list) and candidates:
        top = candidates[0]
        lat, lon = top.get("lat"), top.get("lon") or top.get("lng")
        if lat is not None and lon is not None:
            return float(lat), float(lon), str(top.get("address", "")), json.dumps(top, ensure_ascii=False)
    return None, None, "", json.dumps(data, ensure_ascii=False)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--cache", type=Path, default=Path(".cache/geocode_cache.sqlite"))
    parser.add_argument("--provider", choices=["nominatim", "longdo"], default="nominatim")
    parser.add_argument("--batch-size", type=int, default=25)
    parser.add_argument("--min-interval", type=float, default=1.1)
    parser.add_argument("--user-agent", default=os.environ.get("GEOCODER_USER_AGENT", "osm-pinmap/0.1"))
    parser.add_argument("--longdo-key", default=os.environ.get("LONGDO_MAP_API_KEY", ""))
    args = parser.parse_args()

    if args.provider == "longdo" and not args.longdo_key:
        raise SystemExit("Missing --longdo-key or LONGDO_MAP_API_KEY.")

    with args.input.open("r", encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))

    conn = init_cache(args.cache)
    now_iso = datetime.now(timezone.utc).isoformat()
    out_rows: list[dict[str, Any]] = []
    last_ts = 0.0
    min_interval = max(args.min_interval, 1.1) if args.provider == "nominatim" else args.min_interval

    try:
        for row in rows:
            query = build_query(row)
            key = f"{args.provider}:{query}"
            cached = conn.execute("SELECT lat, lng FROM geocode_cache WHERE cache_key = ?", (key,)).fetchone()
            if cached:
                lat, lng = cached
                status = "MATCHED" if (lat is not None and lng is not None) else "CACHED_MISS"
            else:
                elapsed = time.monotonic() - last_ts
                if elapsed < min_interval:
                    time.sleep(min_interval - elapsed)
                last_ts = time.monotonic()
                try:
                    lat, lng, label, raw = (
                        geocode_longdo(query, args.longdo_key)
                        if args.provider == "longdo"
                        else geocode_nominatim(query, args.user_agent)
                    )
                    status = "MATCHED" if (lat is not None and lng is not None) else "NOT_FOUND"
                except Exception as exc:
                    lat, lng, label, raw, status = None, None, "", str(exc), "ERROR"
                conn.execute(
                    "INSERT OR REPLACE INTO geocode_cache VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (key, args.provider, lat, lng, label, raw, now_iso),
                )
                conn.commit()

            out_rows.append({
                "id": (row.get("id") or "").strip() or str(uuid.uuid4()),
                "version": 1,
                "house_no": (row.get("house_no") or "").strip(),
                "moo": (row.get("moo") or "").strip(),
                "road_or_soi": (row.get("road_or_soi") or "").strip(),
                "subdistrict": (row.get("subdistrict") or "").strip(),
                "district": (row.get("district") or "").strip(),
                "province": (row.get("province") or "ขอนแก่น").strip(),
                "zone_code": (row.get("zone_code") or "").strip(),
                "ref_code": (row.get("ref_code") or "").strip(),
                "lat": "" if lat is None else f"{lat:.6f}",
                "lng": "" if lng is None else f"{lng:.6f}",
                "gps_accuracy": "",
                "visit_status": "PENDING_VISIT",
                "note": (row.get("note") or "").strip(),
                "photo_path": "",
                "photo_drive_id": "",
                "sync_status": "PENDING",
                "deleted_at": "",
                "updated_at": now_iso,
                "geocode_status": status,
            })
    finally:
        conn.close()

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=OUTPUT_COLUMNS)
        writer.writeheader()
        writer.writerows(out_rows)


if __name__ == "__main__":
    main()
