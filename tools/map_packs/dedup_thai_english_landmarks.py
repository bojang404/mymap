#!/usr/bin/env python3
"""Layer 1 spatial deduplicator for MyMap landmark/POI packs.

Merges nearby English-only landmarks into the closest same-category Thai-named
landmark (preserving the English name in `name_en` so English search still works)
and removes near-duplicate same-category Thai entries at the same spot.
"""

from __future__ import annotations

import gzip
import json
import math
import re
from collections import defaultdict
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
ASSETS_DIR = REPO_ROOT / "assets" / "map_packs"
BUILD_DIR = REPO_ROOT / "build_map_packs"

THAI_RE = re.compile(r"[\u0E00-\u0E7F]")
LATIN_RE = re.compile(r"[A-Za-z]")
MOO_RE = re.compile(r"(?:ม\.|หมู่(?:ที่)?\s*)(\d+)")
VILLAGE_TYPES = {
    "moo_village",
    "village",
    "hamlet",
    "town",
    "city",
    "suburb",
    "neighbourhood",
    "quarter",
    "community",
}

CELL_DEG = 0.003  # ~330m grid cells


def has_thai(text: str) -> bool:
    return bool(THAI_RE.search(text))


def is_english_only(text: str) -> bool:
    return (not has_thai(text)) and bool(LATIN_RE.search(text))


def cat_bucket(place_type: str) -> str:
    pt = (place_type or "village").strip().lower()
    return "village" if pt in VILLAGE_TYPES else pt


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (
        math.sin(dlat / 2) ** 2
        + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlon / 2) ** 2
    )
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def item_priority(item: dict[str, Any]) -> tuple[int, int, int]:
    """Higher tuple = preferred canonical record."""
    rid = str(item.get("id") or "")
    name = str(item.get("name") or "")
    pt = str(item.get("place_type") or "")
    src_rank = 0
    if rid.startswith("kk8_moo_") or pt == "moo_village":
        src_rank = 5
    elif rid.startswith("kk_") or rid.startswith("longdo_"):
        src_rank = 4
    elif rid.startswith("thv_"):
        src_rank = 3
    elif rid.startswith("hdx_") or rid.startswith("pl_"):
        src_rank = 2
    else:
        src_rank = 1
    thai_rank = 1 if has_thai(name) else 0
    return (thai_rank, src_rank, len(name))


def merge_name_en(target: dict[str, Any], donor_name: str, donor_name_en: str) -> None:
    existing = str(target.get("name_en") or "").strip()
    existing_lower = existing.lower()
    parts = [existing] if existing else []
    for cand in (donor_name.strip(), donor_name_en.strip()):
        if not cand:
            continue
        if cand.lower() in existing_lower or cand == target.get("name"):
            continue
        parts.append(cand)
        existing_lower = (existing_lower + " " + cand.lower()).strip()
    target["name_en"] = " ".join(parts).strip()


def extract_moo(name: str) -> str | None:
    m = MOO_RE.search(name)
    return m.group(1) if m else None


def normalize_base_thai(name: str) -> str:
    s = name.strip().lower()
    # Keep only the part before ม. / ต. / อ. / จ.
    s = re.split(r"\s+(?:ม\.|หมู่|ต\.|อ\.|จ\.|แขวง|เขต)", s, maxsplit=1)[0]
    for pfx in ("บ้าน", "ชุมชน", "วัด", "โรงเรียน", "รร.", "ปั๊มน้ำมัน", "สถานีบริการน้ำมัน"):
        if s.startswith(pfx) and len(s) > len(pfx) + 1:
            s = s[len(pfx):].strip()
    s = re.sub(r"[\s\-\.\(\)]+", "", s)
    return s


def deduplicate_records(items: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], int, int]:
    # Sort highest priority first so canonical Thai/DOPA records win
    ordered = sorted(items, key=item_priority, reverse=True)

    kept: list[dict[str, Any]] = []
    grid: dict[tuple[str, int, int], list[int]] = defaultdict(list)

    merged_en = 0
    merged_th = 0

    for item in ordered:
        name = str(item.get("name") or "").strip()
        if not name:
            continue
        lat = float(item["lat"])
        lng = float(item["lng"])
        bucket = cat_bucket(str(item.get("place_type") or "village"))
        en_only = is_english_only(name)
        cx = math.floor(lng / CELL_DEG)
        cy = math.floor(lat / CELL_DEG)

        max_en_dist = 300.0 if bucket == "village" else 120.0
        max_th_dist = 250.0 if bucket == "village" else 80.0

        best_idx = -1
        best_dist = 1e9
        base_name = normalize_base_thai(name) if not en_only else ""
        item_moo = extract_moo(name)

        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for ki in grid.get((bucket, cx + dx, cy + dy), ()):
                    cand = kept[ki]
                    cand_id = str(cand.get("id") or "")
                    cand_name = str(cand["name"])
                    # NEVER merge two official DOPA kk8_moo_ villages with each other
                    if str(item.get("id") or "").startswith("kk8_moo_") and cand_id.startswith("kk8_moo_"):
                        continue
                    cand_moo = extract_moo(cand_name)
                    # NEVER merge two official villages that have different หมู่ที่ (e.g. ม.1 vs ม.2)
                    if item_moo and cand_moo and item_moo != cand_moo:
                        continue
                    d = haversine_m(lat, lng, float(cand["lat"]), float(cand["lng"]))
                    if en_only:
                        # Merge English-only into closest Thai-named point in same category
                        if d <= max_en_dist and has_thai(cand_name) and d < best_dist:
                            best_dist = d
                            best_idx = ki
                    else:
                        # Merge same-base-name Thai duplicate within tighter radius
                        if d <= max_th_dist and d < best_dist:
                            cand_base = normalize_base_thai(cand_name)
                            if (
                                base_name
                                and cand_base
                                and (
                                    base_name == cand_base
                                    or (
                                        len(base_name) >= 3
                                        and len(cand_base) >= 3
                                        and (base_name in cand_base or cand_base in base_name)
                                    )
                                )
                            ):
                                best_dist = d
                                best_idx = ki

        if best_idx >= 0:
            merge_name_en(kept[best_idx], name, str(item.get("name_en") or ""))
            if en_only:
                merged_en += 1
            else:
                merged_th += 1
            continue

        new_idx = len(kept)
        kept.append(item)
        grid[(bucket, cx, cy)].append(new_idx)

    kept.sort(key=lambda x: (str(x.get("name") or ""), str(x.get("id") or "")))
    return kept, merged_en, merged_th


def process_file(path: Path) -> None:
    if not path.exists():
        print(f"[skip] Missing {path}")
        return
    is_gz = path.suffix == ".gz"
    if is_gz:
        with gzip.open(path, "rb") as f:
            data = json.loads(f.read().decode("utf-8"))
    else:
        data = json.loads(path.read_text(encoding="utf-8"))

    before = len(data)
    cleaned, merged_en, merged_th = deduplicate_records(data)
    after = len(cleaned)

    raw_bytes = json.dumps(cleaned, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    if is_gz:
        with gzip.open(path, "wb", compresslevel=9) as f:
            f.write(raw_bytes)
        size_label = f"{path.stat().st_size / (1024 * 1024):.2f} MB gz"
    else:
        path.write_bytes(raw_bytes)
        size_label = f"{path.stat().st_size / 1024:.1f} KB"

    print(
        f"[clean] {path.name}: {before:,} -> {after:,} "
        f"(merged {merged_en:,} EN->TH, {merged_th:,} TH-dup) | {size_label}"
    )


def main() -> None:
    targets = [
        ASSETS_DIR / "khonkaen_places.json",
        ASSETS_DIR / "khonkaen_pois.json",
        BUILD_DIR / "th_all_villages.json.gz",
        BUILD_DIR / "th_all_pois.json.gz",
        BUILD_DIR / "th_northeast_pois.json.gz",
        BUILD_DIR / "th_north_pois.json.gz",
        BUILD_DIR / "th_central_pois.json.gz",
        BUILD_DIR / "th_east_pois.json.gz",
        BUILD_DIR / "th_west_pois.json.gz",
        BUILD_DIR / "th_south_pois.json.gz",
    ]
    for t in targets:
        process_file(t)


if __name__ == "__main__":
    main()
