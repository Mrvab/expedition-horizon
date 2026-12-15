#!/usr/bin/env python3
"""
fetch_sketchfab_npcs_and_camps.py

Downloads free open-source (CC0 / CC-BY 4.0) Sketchfab models for:
  - NPCs (Neutral, Helper, Looter + fallbacks) -> scratch/sketchfab_npcs_raw/
  - Camp props (Tents, Watchtower, Campfire, Camp Kit) -> scratch/sketchfab_camps_raw/
Verifies license metadata via Sketchfab Data API v3 and writes metadata.json per asset.
"""

import json
import os
import urllib.request
import zipfile

WORKSPACE_DIR = os.path.abspath(os.path.dirname(os.path.dirname(__file__)))
KEY_PATH = os.path.join(WORKSPACE_DIR, "sketchfabkey")
NPC_RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_npcs_raw")
CAMP_RAW_DIR = os.path.join(WORKSPACE_DIR, "scratch", "sketchfab_camps_raw")

NPC_CANDIDATES = [
    ("neutral_fuse_civilian1", "6fc4bddf4d364e6b9fa2f050011e03ce"),
    ("neutral_fuse_woman1", "c6436897da494b4e8e1f8188aea620c6"),
    ("neutral_ordinary_man", "f658b9e1bb324f2ab1e9f00d7d6b4065"),
    ("neutral_survivor", "38dd20dd26b94e318099282d4e7430ba"),
    ("helper_striker14", "da288adbddf949aa85962968732f0999"),
    ("helper_tactical", "342501b0c84843a3a418319c31ea26fa"),
    ("helper_soldier", "daf5de38902e458aa57ff5ba9460ca02"),
    ("looter_bandit", "d6cf54210a564ff5ab2c288bac7cd66f"),
    ("looter_hostage", "dae7e2ff73cd4ece8d7655d1f4fcbb1b"),
    ("looter_cultist", "63af0c04ad5d4d6180c15dd0c09d6a3a"),
    ("looter_punk", "171f3928bad54956a4c51c58c4b97fd5"),
    ("looter_cowboy", "cb56d05815164554be9d5dfecf780d22"),
    ("looter_thief", "d2ac51f6cf5840b5af74b96fb46fc753"),
]

CAMP_CANDIDATES = [
    ("camp_jungle_tent", "52332b0f55f24c739215342954e49f54"),
    ("camp_stylized_tent", "e5a32b9c07a941f78411bd1145f85fdf"),
    ("camp_watchtower", "963071f5fe404970a40b166bcee430b8"),
    ("camp_fire", "ebb469d5ea764316b3f443e22efa94c0"),
    ("camp_lowpoly_kit", "2956e8c9289c43149ffc97ec522d58b2"),
    ("camp_forest_props", "200a27a420f344c796dbf68141e1fc86"),
]


def load_key() -> str:
    with open(KEY_PATH, "r", encoding="utf-8") as f:
        return f.read().strip()


def api_json(url: str, key: str) -> dict:
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": f"Token {key}",
            "User-Agent": "ExpeditionHorizon/1.0",
        },
    )
    with urllib.request.urlopen(req, timeout=25) as r:
        return json.loads(r.read().decode("utf-8"))


def download_file(url: str, dest: str) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": "ExpeditionHorizon/1.0"})
    with urllib.request.urlopen(req, timeout=60) as r, open(dest, "wb") as out:
        while True:
            chunk = r.read(65536)
            if not chunk:
                break
            out.write(chunk)


def fetch_group(items: list[tuple[str, str]], base_dir: str, key: str) -> None:
    os.makedirs(base_dir, exist_ok=True)
    for slug, uid in items:
        target_dir = os.path.join(base_dir, slug)
        meta_path = os.path.join(target_dir, "metadata.json")
        extracted_dir = os.path.join(target_dir, "extracted")
        if os.path.exists(meta_path) and os.path.isdir(extracted_dir) and os.listdir(extracted_dir):
            print(f"[CACHED] {slug} ({uid})")
            continue

        os.makedirs(target_dir, exist_ok=True)
        detail = api_json(f"https://api.sketchfab.com/v3/models/{uid}", key)
        lic = detail.get("license") or {}
        lic_slug = lic.get("slug", "")
        if lic_slug not in ("cc0", "by", "by-sa"):
            print(f"[SKIP LICENSE={lic_slug}] {slug}: {detail.get('name')}")
            continue

        dl_info = api_json(f"https://api.sketchfab.com/v3/models/{uid}/download", key)
        chosen_fmt = None
        chosen_url = None
        for fmt in ("glb", "gltf", "source"):
            entry = dl_info.get(fmt)
            if isinstance(entry, dict) and entry.get("url"):
                chosen_fmt = fmt
                chosen_url = entry["url"]
                break

        if not chosen_url:
            print(f"[NO DOWNLOAD URL] {slug} ({uid})")
            continue

        ext = ".glb" if chosen_fmt == "glb" else ".zip"
        arc_path = os.path.join(target_dir, f"archive{ext}")
        print(f"[DOWNLOADING {chosen_fmt}] {slug}: {detail.get('name')} [{lic_slug}] by {(detail.get('user') or {}).get('username')}")
        download_file(chosen_url, arc_path)

        os.makedirs(extracted_dir, exist_ok=True)
        if ext == ".glb":
            os.replace(arc_path, os.path.join(extracted_dir, f"{slug}.glb"))
        else:
            with zipfile.ZipFile(arc_path, "r") as zf:
                zf.extractall(extracted_dir)

        meta = {
            "slug": slug,
            "uid": uid,
            "name": detail.get("name"),
            "author": (detail.get("user") or {}).get("username"),
            "display_name": (detail.get("user") or {}).get("displayName"),
            "viewer_url": detail.get("viewerUrl"),
            "license_slug": lic_slug,
            "license_label": lic.get("label"),
            "license_url": lic.get("url"),
            "vertex_count": detail.get("vertexCount"),
            "face_count": detail.get("faceCount"),
            "format": chosen_fmt,
        }
        with open(meta_path, "w", encoding="utf-8") as mf:
            json.dump(meta, mf, indent=2)

        files = []
        for root_p, _, fns in os.walk(extracted_dir):
            for fn in fns:
                files.append(os.path.relpath(os.path.join(root_p, fn), extracted_dir))
        print(f"  -> extracted {len(files)} files: {files[:8]}")


def main() -> None:
    key = load_key()
    print("=== Fetching Sketchfab NPC Candidates ===")
    fetch_group(NPC_CANDIDATES, NPC_RAW_DIR, key)
    print("\n=== Fetching Sketchfab Camp Candidates ===")
    fetch_group(CAMP_CANDIDATES, CAMP_RAW_DIR, key)


if __name__ == "__main__":
    main()
