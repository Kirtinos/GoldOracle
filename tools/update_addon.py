#!/usr/bin/env python3
"""
GoldOracle self-update.

Checks the "release" branch of your private GitHub repository for a newer version
(the "## Version:" line of the .toc), downloads it and updates the addon folder in place.
Only finished versions are pushed to that branch. Your saved data is not touched:
it lives in WoW's WTF folder and in %LOCALAPPDATA%\\GoldOracle, not in the addon folder.

Needs a read-only GitHub token in config.ini (see README, "Automatic updates"):

  [update]
  repo = Kirtinos/GoldOracle
  github_token = github_pat_...

Run on its own:  python update_addon.py            (update if newer)
                 python update_addon.py --check    (only say whether there is one)
"""
import argparse
import configparser
import io
import json
import os
import re
import shutil
import sys
import urllib.error
import urllib.request
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402

UA = "GoldOracle-updater/1.0"
# Never overwrite these: they are written by the companion on your PC.
KEEP = {"NewsData.lua", "MarketData.lua", "tools/config.ini"}
# Never install these from the repository.
SKIP_PREFIXES = ("tests/", ".github/", ".gitignore")


def version_tuple(v):
    m = re.match(r"^v?(\d+)\.(\d+)\.(\d+)$", v.strip())
    return tuple(int(x) for x in m.groups()) if m else None


def installed_version(addon_dir):
    for toc in ("GoldOracle_Forever.toc", "GoldOracle.toc"):
        p = os.path.join(addon_dir, toc)
        if os.path.exists(p):
            with open(p, encoding="utf-8", errors="replace") as f:
                m = re.search(r"^## Version:\s*(\S+)", f.read(), re.M)
            if m:
                return m.group(1)
    return "0.0.0"


def api(url, token, raw=False):
    req = urllib.request.Request(url, headers={
        "Authorization": f"Bearer {token}", "User-Agent": UA,
        "Accept": "application/vnd.github.raw+json" if raw else "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28"})
    with urllib.request.urlopen(req, timeout=60) as r:
        data = r.read()
    return data if raw else json.loads(data.decode("utf-8"))


def published_version(repo, branch, token):
    """Version on the release branch, read from its .toc file."""
    raw = api(f"https://api.github.com/repos/{repo}/contents/GoldOracle_Forever.toc?ref={branch}", token, raw=True)
    m = re.search(r"^## Version:\s*(\S+)", raw.decode("utf-8", "replace"), re.M)
    return m.group(1) if m else None


def install_zip(blob, addon_dir):
    """Write changed files in place; remove files the new version no longer has."""
    zf = zipfile.ZipFile(io.BytesIO(blob))
    names = [n for n in zf.namelist() if not n.endswith("/")]
    root = names[0].split("/", 1)[0] + "/" if names else ""
    new_files = {}
    for n in names:
        rel = n[len(root):] if n.startswith(root) else n
        if not rel or rel.startswith(SKIP_PREFIXES) or rel in KEEP:
            continue
        new_files[rel] = zf.read(n)
    changed = 0
    for rel, data in new_files.items():
        dest = os.path.join(addon_dir, *rel.split("/"))
        if os.path.exists(dest):
            with open(dest, "rb") as f:
                if f.read() == data:
                    continue
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        tmp = dest + ".new"
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, dest)
        changed += 1
    # remove addon files that the new version dropped (only .lua/.toc/.xml/.py/.bat/.md/.ini.example)
    removed = 0
    for dirpath, _, files in os.walk(addon_dir):
        for fn in files:
            full = os.path.join(dirpath, fn)
            rel = os.path.relpath(full, addon_dir).replace(os.sep, "/")
            if rel in new_files or rel in KEEP or "__pycache__" in rel:
                continue
            if rel.endswith((".lua", ".toc", ".xml", ".py", ".bat")) and not rel.startswith("tools/config"):
                os.remove(full)
                removed += 1
    return changed, removed


def check_and_update(cfg_path=None, only_check=False):
    """Returns the new version string if the addon was updated, else None."""
    cp = configparser.ConfigParser()
    cp.read(common.find_config(cfg_path), encoding="utf-8")
    addon_dir = cp.get("game", "addon_dir", fallback="").strip()
    repo = cp.get("update", "repo", fallback="Kirtinos/GoldOracle").strip()
    token = cp.get("update", "github_token", fallback="").strip()
    branch = cp.get("update", "branch", fallback="release").strip() or "release"
    if not token:
        print("  auto-update is off: add github_token under [update] in config.ini (see README).")
        return None
    if not os.path.isdir(addon_dir):
        print(f"  auto-update skipped: addon_dir not found ({addon_dir})")
        return None
    have = installed_version(addon_dir)
    new = published_version(repo, branch, token)
    if not new or not version_tuple(new):
        print("  no version published yet.")
        return None
    if version_tuple(new) <= (version_tuple(have) or (0, 0, 0)):
        print(f"  GoldOracle {have} is up to date.")
        return None
    if only_check:
        print(f"  update available: {have} -> {new}")
        return None
    blob = api(f"https://api.github.com/repos/{repo}/zipball/{branch}", token, raw=True)
    changed, removed = install_zip(blob, addon_dir)
    print(f"  updated GoldOracle {have} -> {new} ({changed} files changed, {removed} removed).")
    print("  In game: /reload (or log in) to load the new version. Your history is kept.")
    return new


def main():
    ap = argparse.ArgumentParser(description="Update GoldOracle from your GitHub repository.")
    ap.add_argument("--config")
    ap.add_argument("--check", action="store_true", help="only report whether an update exists")
    args = ap.parse_args()
    try:
        check_and_update(args.config, args.check)
    except urllib.error.HTTPError as e:
        if e.code in (401, 403, 404):
            sys.exit(f"GitHub refused the request (HTTP {e.code}). Check github_token and repo in config.ini; "
                     "the token needs read access to the repository's Contents.")
        raise


if __name__ == "__main__":
    main()
