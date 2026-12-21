#!/usr/bin/env python3
"""Build offline OpenMapTiles .mbtiles packs for Khon Kaen & Thailand regions using Planetiler.

Usage examples:
  python tools/map_packs/build_map_packs.py --packs kk_8districts kk_province
  python tools/map_packs/build_map_packs.py --all
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

PLANETILER_URL = "https://github.com/onthegomap/planetiler/releases/latest/download/planetiler.jar"
THAILAND_PBF_URL = "https://download.geofabrik.de/asia/thailand-latest.osm.pbf"

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CATALOG = REPO_ROOT / "assets" / "map_packs" / "pack_catalog.json"
DEFAULT_CACHE = REPO_ROOT / "tools" / "map_packs" / ".cache"
DEFAULT_OUTPUT = REPO_ROOT / "build_map_packs"


def download_if_missing(url: str, dest: Path, label: str) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"[cache] Using existing {label}: {dest} ({dest.stat().st_size / (1024 * 1024):.1f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    print(f"[download] Fetching {label} from {url} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "osm-pinmap-builder/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp, tmp.open("wb") as out:
        shutil.copyfileobj(resp, out, length=1024 * 1024)
    tmp.replace(dest)
    print(f"[download] Saved {label}: {dest} ({dest.stat().st_size / (1024 * 1024):.1f} MB)")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def resolve_java(explicit_java: str | None) -> str:
    if explicit_java:
        return explicit_java
    for win_jdk in (Path(r"C:\Android\jdk-25\bin\java.exe"), Path(r"C:\Android\jdk-21\bin\java.exe")):
        if win_jdk.exists():
            return str(win_jdk)
    java_home = os.environ.get("JAVA_HOME")
    if java_home:
        candidate = Path(java_home) / "bin" / ("java.exe" if os.name == "nt" else "java")
        if candidate.exists():
            return str(candidate)
    return "java"


def build_pack(
    java_bin: str,
    planetiler_jar: Path,
    osm_pbf: Path,
    sources_dir: Path,
    output_dir: Path,
    pack: dict[str, Any],
    heap_gb: int,
    force: bool,
) -> Path:
    out_file = output_dir / pack["file_name"]
    if out_file.exists() and out_file.stat().st_size > 0 and not force:
        print(f"[skip] {pack['id']} already exists: {out_file}")
        return out_file

    output_dir.mkdir(parents=True, exist_ok=True)
    bounds_str = ",".join(str(x) for x in pack["bounds"])
    max_zoom = int(pack.get("max_zoom", 14))

    cmd = [
        java_bin,
        f"-Xmx{heap_gb}g",
        "-jar",
        str(planetiler_jar),
        f"--osm-path={osm_pbf}",
        f"--download-dir={sources_dir}",
        "--download",
        f"--bounds={bounds_str}",
        f"--maxzoom={max_zoom}",
        f"--output={out_file}",
        "--force",
        "--languages=th,en",
        "--nodemap-type=sparsearray",
        "--storage=ram",
    ]
    print(f"\n[build] Generating pack '{pack['id']}' ({pack['name_th']}) bounds={bounds_str} maxzoom={max_zoom}")
    subprocess.run(cmd, check=True)
    print(f"[done] {pack['id']} -> {out_file} ({out_file.stat().st_size / (1024 * 1024):.2f} MB)")
    return out_file


def main() -> None:
    parser = argparse.ArgumentParser(description="Build offline .mbtiles map packs via Planetiler.")
    parser.add_argument("--catalog", type=Path, default=DEFAULT_CATALOG)
    parser.add_argument("--cache-dir", type=Path, default=DEFAULT_CACHE)
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--packs", nargs="*", help="Pack IDs to build (e.g. kk_8districts kk_province)")
    parser.add_argument("--tier", choices=["core", "addon_province", "addon_region"], help="Build all packs in a tier")
    parser.add_argument("--all", action="store_true", help="Build all packs in catalog (core + province + 6 regions)")
    parser.add_argument("--heap-gb", type=int, default=4)
    parser.add_argument("--java", default=None, help="Path to java binary")
    parser.add_argument("--force", action="store_true", help="Rebuild existing .mbtiles files")
    args = parser.parse_args()

    catalog = json.loads(args.catalog.read_text(encoding="utf-8"))
    all_packs: list[dict[str, Any]] = catalog["packs"]

    if args.all:
        selected = all_packs
    elif args.packs:
        wanted = set(args.packs)
        selected = [p for p in all_packs if p["id"] in wanted]
        missing = wanted - {p["id"] for p in selected}
        if missing:
            raise SystemExit(f"Unknown pack IDs: {', '.join(sorted(missing))}")
    elif args.tier:
        selected = [p for p in all_packs if p["tier"] == args.tier]
    else:
        selected = [p for p in all_packs if p["tier"] in ("core", "addon_province")]

    java_bin = resolve_java(args.java)
    planetiler_jar = args.cache_dir / "planetiler.jar"
    sources_dir = args.cache_dir / "sources"
    osm_pbf = sources_dir / "thailand-latest.osm.pbf"

    download_if_missing(PLANETILER_URL, planetiler_jar, "planetiler.jar")
    download_if_missing(THAILAND_PBF_URL, osm_pbf, "thailand-latest.osm.pbf")

    for pack in selected:
        build_pack(
            java_bin=java_bin,
            planetiler_jar=planetiler_jar,
            osm_pbf=osm_pbf,
            sources_dir=sources_dir,
            output_dir=args.output_dir,
            pack=pack,
            heap_gb=args.heap_gb,
            force=args.force,
        )

    # Rebuild manifest.json for all generated .mbtiles present in output_dir
    manifest_entries = []
    for pack in all_packs:
        out_file = args.output_dir / pack["file_name"]
        if out_file.exists() and out_file.stat().st_size > 0:
            size_bytes = out_file.stat().st_size
            manifest_entries.append({
                "id": pack["id"],
                "tier": pack["tier"],
                "name_th": pack["name_th"],
                "file_name": pack["file_name"],
                "size_bytes": size_bytes,
                "size_mb": round(size_bytes / (1024 * 1024), 2),
                "sha256": sha256_file(out_file),
                "bounds": pack["bounds"],
                "max_zoom": pack.get("max_zoom", 14),
            })

    manifest_path = args.output_dir / "manifest.json"
    manifest_path.write_text(
        json.dumps(
            {
                "generated_at": datetime.now(timezone.utc).isoformat(),
                "packs": manifest_entries,
            },
            ensure_ascii=False,
            indent=2,
        ),
        encoding="utf-8",
    )
    print(f"\n[manifest] Wrote {manifest_path} ({len(manifest_entries)} packs)")


if __name__ == "__main__":
    main()
