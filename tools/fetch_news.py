#!/usr/bin/env python3
"""
GoldOracle news fetcher.

WoW addons cannot use the internet, so this script runs on your PC. It reads
Blizzard's public forum (the "Blizzard Tracker" feed of staff posts), keeps the
WoW: Forever hotfix and patch-note posts, and writes them into the addon's
NewsData.lua. The addon picks them up the next time you log in or type /reload.

Only the Python standard library is needed (Python 3.8+).

Examples:
  python fetch_news.py --addon-dir "C:\\Program Files (x86)\\World of Warcraft\\_forever_\\Interface\\AddOns\\GoldOracle"
  python fetch_news.py --region eu --watch 30          # check every 30 minutes
  python fetch_news.py --file hotfixes.txt --title "Hotfixes Dec 11"   # use a saved text file
"""
import argparse
import common
import hashlib
import html
import json
import os
import re
import sys
import time
import urllib.request
from datetime import datetime

DEFAULT_DIR = r"C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\GoldOracle"
FORUM = {"us": "https://us.forums.blizzard.com/en/wow", "eu": "https://eu.forums.blizzard.com/en/wow"}
TITLE_MUST = ["forever"]
TITLE_ANY = ["hotfix", "patch notes", "maintenance", "update", "economy", "auction", "change",
             "raid", "phase", "roadmap", "coming", "announc", "schedule", "open", "launch", "event",
             "profession", "darkmoon", "season", "content"]
KEEP_POSTS = 40
UA = "GoldOracle-news/0.1 (personal WoW addon helper)"


def get_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode("utf-8"))


def get_text(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def clean(text):
    """Strip HTML/Markdown so the addon sees plain sentences."""
    text = re.sub(r"<br\s*/?>|</p>|</li>|</h\d>", "\n", text, flags=re.I)
    text = re.sub(r"<[^>]+>", " ", text)
    text = html.unescape(text)
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)      # markdown links
    text = re.sub(r"\*\*|__", "", text)                       # bold markers
    text = re.sub(r"^[\s>*#\-]+", "", text, flags=re.M)       # bullets, headers, quotes
    text = re.sub(r"[ \t]+", " ", text)
    text = re.sub(r"\n\s*\n+", "\n", text)
    return text.strip()


def wanted(title):
    t = (title or "").lower()
    return all(w in t for w in TITLE_MUST) and any(w in t for w in TITLE_ANY)


def to_epoch(iso):
    try:
        return int(datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp())
    except Exception:
        return int(time.time())


def fetch_tracker(region):
    """Recent Blizzard staff posts, filtered to WoW: Forever hotfix/patch topics."""
    base = FORUM[region]
    data = get_json(f"{base}/groups/blizzard-tracker/posts.json")
    items = data if isinstance(data, list) else data.get("posts", data.get("latest_posts", []))
    posts = []
    for p in items:
        title = p.get("topic_title") or p.get("title") or ""
        if not wanted(title):
            continue
        topic_id, number = p.get("topic_id"), p.get("post_number", 1)
        if not topic_id:
            continue
        try:
            raw = get_text(f"{base}/raw/{topic_id}/{number}")
        except Exception as e:  # fall back to whatever the feed gave us
            print(f"  could not read post {topic_id}/{number}: {e}")
            raw = p.get("cooked") or p.get("excerpt") or ""
        posts.append({
            "id": f"{region}-{topic_id}-{number}",
            "title": title + (f" (post {number})" if number and number > 1 else ""),
            "date": to_epoch(p.get("created_at", "")),
            "url": f"{base}/t/{topic_id}/{number}",
            "text": clean(raw),
        })
        time.sleep(0.5)  # be polite to the forum
    return posts


def lua_string(s):
    level = 0
    while ("]" + "=" * level + "]") in s:
        level += 1
    eq = "=" * level
    return f"[{eq}[\n{s}]{eq}]"


def read_existing(path):
    """Keep earlier posts so the addon never loses notes it has not seen yet."""
    side = os.path.join(common.ensure_data_dir(), "news.json")
    if not os.path.exists(side) and os.path.exists(path + ".json"):
        side = path + ".json"            # older versions kept it in the addon folder
    if os.path.exists(side):
        try:
            with open(side, encoding="utf-8") as f:
                return json.load(f)
        except Exception:
            pass
    return []


def write_news(addon_dir, posts):
    path = os.path.join(addon_dir, "NewsData.lua")
    merged = {p["id"]: p for p in read_existing(path)}
    added = 0
    for p in posts:
        if p["id"] not in merged and p["text"]:
            added += 1
        if p["text"]:
            merged[p["id"]] = p
    ordered = sorted(merged.values(), key=lambda p: p["date"])[-KEEP_POSTS:]
    lines = ["-- Written by tools/fetch_news.py. Do not edit by hand.",
             f"GoldOracle_ExternalNews = {{ generated = {int(time.time())}, posts = {{"]
    for p in ordered:
        lines.append("  {")
        lines.append(f"    id = {lua_string(p['id'])},")
        lines.append(f"    title = {lua_string(p['title'])},")
        lines.append(f"    date = {int(p['date'])},")
        lines.append(f"    url = {lua_string(p.get('url', ''))},")
        lines.append(f"    text = {lua_string(p['text'])},")
        lines.append("  },")
    lines.append("} }")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(tmp, path)
    with open(os.path.join(common.ensure_data_dir(), "news.json"), "w", encoding="utf-8") as f:
        json.dump(ordered, f)
    return added, len(ordered)


def run_once(args):
    if args.file:
        with open(args.file, encoding="utf-8") as f:
            text = clean(f.read())
        posts = [{"id": "file-" + hashlib.md5(text.encode("utf-8")).hexdigest()[:12], "title": args.title or os.path.basename(args.file),
                  "date": int(time.time()), "url": "", "text": text}]
    else:
        posts = fetch_tracker(args.region)
    added, total = write_news(args.addon_dir, posts)
    stamp = datetime.now().strftime("%H:%M")
    print(f"[{stamp}] {len(posts)} matching post(s), {added} new. NewsData.lua now holds {total}.")
    if added:
        print("        In game: /reload (or log in) to analyze them.")
    # copy GoldOracle's saved data (ledger, history, settings) outside the WoW folder
    try:
        if common.backup_saved_variables(args.addon_dir, getattr(args, "wtf_dir", "")):
            print(f"        Saved data backed up to {os.path.join(common.ensure_data_dir(), 'backups')}")
    except OSError as e:
        print(f"        Backup skipped: {e}")


def main():
    ap = argparse.ArgumentParser(description="Fetch WoW: Forever hotfix notes for GoldOracle.")
    ap.add_argument("--addon-dir", default=DEFAULT_DIR, help="GoldOracle addon folder")
    ap.add_argument("--region", choices=["us", "eu"], default="us")
    ap.add_argument("--watch", type=int, default=0, help="repeat every N minutes (0 = run once)")
    ap.add_argument("--file", help="analyze a saved text/HTML file instead of the forum")
    ap.add_argument("--title", help="title for --file")
    ap.add_argument("--config", help="read region and addon_dir from config.ini")
    args = ap.parse_args()
    if args.config or not args.file:
        import configparser
        cp = configparser.ConfigParser()
        cp.read(common.find_config(args.config), encoding="utf-8")
        args.addon_dir = cp.get("game", "addon_dir", fallback=args.addon_dir).strip() or args.addon_dir
        args.region = cp.get("game", "region", fallback=args.region).strip().lower() or args.region
        args.wtf_dir = cp.get("game", "wtf_dir", fallback="").strip()
    if not os.path.isdir(args.addon_dir):
        sys.exit(f"Addon folder not found: {args.addon_dir}\nPass --addon-dir with the GoldOracle folder path.")
    while True:
        try:
            run_once(args)
        except Exception as e:
            print(f"Fetch failed: {e}")
            if args.watch == 0:
                sys.exit(1)
        if args.watch <= 0:
            break
        time.sleep(args.watch * 60)


if __name__ == "__main__":
    main()
