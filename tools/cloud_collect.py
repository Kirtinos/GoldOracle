"""
GoldOracle cloud collector: runs every hour on GitHub (.github/workflows/collect.yml), so
prices are recorded even while your PC is off. Your PC's companion downloads what it
collected (tools/cloud_sync.py) and fills its history with it.

It fetches your faction's auction house, the neutral Blackwater house and the lead
markets (other regions that often move first), and writes one compressed snapshot:
    {"v": 1, "ts": ..., "rs", "fac", "neu", "names", "leads": [[key, label]],
     "snap": [[house, item, min, market, qty, listings], ...],
     "sold": [[house, item, qty, value], ...]}
Sales are worked out by comparing with the previous hour's listings, which the workflow
keeps between runs in a small state file (GitHub's cache).

Settings come from environment variables (the workflow sets them from the repository's
secrets and variables):
    BNET_CLIENT_ID, BNET_CLIENT_SECRET   Battle.net API client (secrets)
    GO_REGION (eu), GO_FACTION (Horde), GO_RULESET_ID, GO_FACTION_HOUSE_ID,
    GO_NEUTRAL_HOUSE_ID (found automatically when empty), GO_LEAD_MARKETS (us:pvp:horde)
"""
import argparse
import gzip
import json
import os
import sqlite3
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_auctions as fa  # noqa: E402


class Everything:
    """Stands in for "the items you care about": in the cloud we keep every item."""
    def __contains__(self, _):
        return True


def cfg_from_env(env=os.environ):
    g = lambda k, d="": (env.get(k) or d).strip()
    region = g("GO_REGION", "eu").lower()
    cfg = {
        "client_id": g("BNET_CLIENT_ID"), "client_secret": g("BNET_CLIENT_SECRET"),
        "region": region, "faction": g("GO_FACTION", "Horde"),
        "ruleset_id": g("GO_RULESET_ID"), "faction_house_id": g("GO_FACTION_HOUSE_ID"),
        "neutral_house_id": g("GO_NEUTRAL_HOUSE_ID"),
        "namespace": f"dynamic-forever-{region}", "locale": "en_GB" if region == "eu" else "en_US",
        "auctions_path": "/data/wow/ruleset/{ruleset}/auctions/{house}",
        "commodities_path": "/data/wow/ruleset/{ruleset}/auctions/{house}/commodities",
        "houses_path": "/data/wow/ruleset/{ruleset}/auctions/index",
        "lead_markets": g("GO_LEAD_MARKETS", "us:pvp:horde"),
    }
    if not cfg["client_id"] or not cfg["client_secret"]:
        sys.exit("BNET_CLIENT_ID / BNET_CLIENT_SECRET are not set. Add them as repository secrets (see the README).")
    return cfg


def open_state(path):
    db = sqlite3.connect(path)
    db.executescript("""
    CREATE TABLE IF NOT EXISTS prev (house TEXT, aid INTEGER, item INTEGER, qty INTEGER, unit INTEGER, tl TEXT,
                                     PRIMARY KEY (house, aid));
    CREATE TABLE IF NOT EXISTS snap (ts INTEGER, house TEXT, item INTEGER, minp INTEGER, mkt INTEGER,
                                     qty INTEGER, n INTEGER);
    CREATE TABLE IF NOT EXISTS sold (ts INTEGER, house TEXT, item INTEGER, qty INTEGER, value INTEGER);
    CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT);
    """)
    return db


def collect(api, cfg, db, now=None):
    """One hour's snapshot. Returns the snapshot dict (also cleared from the state file)."""
    now = now or int(time.time())
    rs, fac, neu, names = fa.discover(api, cfg)
    everything = Everything()
    for house in (fac, neu):
        if not house:
            continue
        payloads = [api.get(p.format(ruleset=rs, house=house), allow_404=True)
                    for p in (cfg["auctions_path"], cfg["commodities_path"])]
        if any(payloads):
            n, sold, gap = fa.record_house(db, house, list(fa.normalise(payloads)), now, everything)
            print(f"  house {names.get(house, house)}: {n} listings, ~{sold} units sold since last run")
    leads = fa.record_leads(api, cfg, db, now, everything)
    snap = {
        "v": 1, "ts": now, "region": cfg["region"], "rs": rs, "fac": fac, "neu": neu,
        "names": names, "leads": [list(x) for x in leads],
        "snap": [list(r) for r in db.execute("SELECT house, item, minp, mkt, qty, n FROM snap WHERE ts=?", (now,))],
        "sold": [list(r) for r in db.execute("SELECT house, item, qty, value FROM sold WHERE ts=?", (now,))],
    }
    # the state file only needs the listings (for next hour's sales) and the last run time
    db.execute("DELETE FROM snap"); db.execute("DELETE FROM sold"); db.commit()
    return snap


def main():
    ap = argparse.ArgumentParser(description="Collect one hour of WoW: Forever auction data (runs on GitHub).")
    ap.add_argument("--state", default="cloud_state.sqlite")
    ap.add_argument("--out", default="snapshot.json.gz")
    args = ap.parse_args()
    cfg = cfg_from_env()
    db = open_state(args.state)
    snap = collect(fa.Api(cfg), cfg, db)
    with gzip.open(args.out, "wt", encoding="utf-8") as fh:
        json.dump(snap, fh, separators=(",", ":"))
    print(f"snapshot: {len(snap['snap'])} item prices, {len(snap['sold'])} items sold, "
          f"{os.path.getsize(args.out) // 1024} KB")


if __name__ == "__main__":
    main()
