"""
GoldOracle shared data: runs on GitHub after each hourly collection (.github/workflows/collect.yml)
and builds the files the addon reads, so friends need no Battle.net keys, no GitHub token and
no settings: their companion (GoldOracleCompanion.exe, "shared" mode) just downloads them from
the repository's "data" release.

    MarketData.lua   prices, history, sales, forecasts model, every item's latest price
    NewsData.lua     Blizzard hotfix posts and Wowhead news
    PastPrices.lua   about a month of past prices (Data by Umbral Market)

It keeps its own price history between runs (GitHub's cache): the tracked items and the
biggest sellers for 30 days, and every item's sales for a day (tooltips' "Last 24h").

    python3 tools/cloud_publish.py --history hist --snapshot snapshot.json.gz --out out
"""
import argparse
import gzip
import json
import os
import sys
import time
import types

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cloud_sync         # noqa: E402
import common             # noqa: E402
import fetch_auctions as fa   # noqa: E402
import fetch_news         # noqa: E402
import history_import     # noqa: E402

TOP_SELLERS = 400          # beyond the tracked items, keep history for this many top sellers
ALL_SOLD_HOURS = 26        # every item's sales are kept this long (for "Last 24h")


def keep_set(snap, interest):
    """Tracked items plus this hour's biggest sellers by gold, per house."""
    by_value = {}
    for h, i, q, v in snap.get("sold", []):
        by_value[i] = by_value.get(i, 0) + (v or 0)
    top = sorted(by_value, key=by_value.get, reverse=True)[:TOP_SELLERS]
    return set(interest) | set(top)


def add_snapshot(db, snap, keep):
    """Store one snapshot: prices only for `keep`, sales for every item (pruned after a day),
    and every item's latest price (cloud_sync.store does that)."""
    slim = dict(snap)
    slim["snap"] = [r for r in snap.get("snap", []) if r[1] in keep]
    cloud_sync.store(db, slim, keep, wide=False)
    # store() saved the latest prices from the slim list only: redo them from the full list
    by_house = {}
    for h, i, mn, mk, q, n in snap.get("snap", []):
        by_house.setdefault(h, []).append((i, mn, q))
    for h, rows in by_house.items():
        fa.store_latest(db, h, rows, int(snap["ts"]))
    # the whole of the faction house, thinned, for the Market tab (from the full list too)
    sold_by = {}
    for h, i, q, _ in snap.get("sold", []):
        sold_by.setdefault(h, {})[i] = sold_by.get(h, {}).get(i, 0) + (q or 0)
    facs = snap.get("facs") or ([snap["fac"]] if snap.get("fac") else [])
    for h in facs:
        if by_house.get(h):
            fa.store_wide(db, h, by_house[h], int(snap["ts"]), sold_by.get(h, {}))
    fa.thin_wide(db, int(snap["ts"]))
    now = int(snap["ts"])
    db.execute("DELETE FROM sold WHERE ts < ? AND item NOT IN (%s)" % ",".join(str(int(i)) for i in keep) if keep
               else "DELETE FROM sold WHERE ts < ?", (now - ALL_SOLD_HOURS * 3600,))
    cutoff = now - fa.KEEP_DAYS * 86400
    db.execute("DELETE FROM snap WHERE ts < ?", (cutoff,))
    db.execute("DELETE FROM sold WHERE ts < ?", (cutoff,))
    db.commit()


def build(history_dir, snapshot_path, out_dir, repo_dir, region, faction, ruleset):
    os.makedirs(history_dir, exist_ok=True)
    os.makedirs(out_dir, exist_ok=True)
    fa.DATA_DIR = history_dir
    db = fa.open_db()
    with gzip.open(snapshot_path, "rt", encoding="utf-8") as fh:
        snap = json.load(fh)
    interest = fa.interest_ids({"addon_dir": repo_dir, "wtf_dir": os.path.join(history_dir, "no-wtf")})
    # once: the snapshots GitHub still keeps go into the whole-house history (Market tab)
    token, repo = os.environ.get("GH_TOKEN"), os.environ.get("GITHUB_REPOSITORY")
    if token and repo:
        try:
            n = cloud_sync.backfill_wide(db, repo, token)
            if n:
                print(f"  Market history filled in from {n} earlier snapshot(s)")
        except Exception as e:
            print(f"  Market history backfill skipped ({e})")
    add_snapshot(db, snap, keep_set(snap, interest))
    fac, neu = snap.get("fac"), snap.get("neu")
    if not fac:
        print("  shared data: your faction's auction house isn't set (GO_FACTION_HOUSE_ID): not published")
        return False
    now = int(snap["ts"])
    cfg = {"region": region, "faction": faction, "ruleset": ruleset, "addon_dir": out_dir,
           "wtf_dir": os.path.join(history_dir, "no-wtf"), "model": True, "history_import": True,
           "house_id": fac, "force_history": False}
    real_interest = fa.interest_ids
    fa.interest_ids = lambda _cfg: set(interest)       # the item list comes from the repository, not out/
    try:
        fa.finish(db, cfg, fac, neu, snap.get("names", {}), now, [tuple(x) for x in snap.get("leads", [])])
    finally:
        fa.interest_ids = real_interest
    n = history_import.write_lua(db, out_dir, interest, now)
    print(f"  PastPrices.lua written with {n} items")
    try:
        fetch_news.run_once(types.SimpleNamespace(file=None, title=None, region=region, addon_dir=out_dir,
                                                  wtf_dir="", wowhead=True, wowhead_feed=""))
    except Exception as e:          # news is optional: publish prices anyway
        print(f"  news skipped: {e}")
    return True


def main():
    ap = argparse.ArgumentParser(description="Build GoldOracle's shared data files on GitHub.")
    ap.add_argument("--history", default="hist")
    ap.add_argument("--snapshot", default="snapshot.json.gz")
    ap.add_argument("--out", default="out")
    ap.add_argument("--repo", default=".")
    args = ap.parse_args()
    region = (os.environ.get("GO_REGION") or "eu").strip().lower()
    faction = (os.environ.get("GO_FACTION") or "Horde").strip()
    t0 = time.time()
    ok = build(args.history, args.snapshot, args.out, args.repo, region, faction, "pvp")
    print(f"shared data: {'built' if ok else 'not built'} in {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
