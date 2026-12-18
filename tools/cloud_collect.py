"""
GoldOracle cloud collector: runs every hour on GitHub (.github/workflows/collect.yml), so
prices are recorded even while your PC is off. Your PC's companion downloads what it
collected (tools/cloud_sync.py) and fills its history with it.

It fetches your faction's auction house, the neutral Blackwater house and the lead
markets (other regions that often move first), and writes one compressed snapshot:
    {"v": 2, "ts": ..., "rs", "fac", "neu", "facs", "neus", "names", "leads": [[key, label]],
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
import hashlib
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
        "repo_dir": g("GO_REPO_DIR", "."),      # the checked-out repository (Items.lua, FarmsData.lua)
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


NEUTRAL_WORDS = ("blackwater", "neutral", "steamwheedle")


def candidates(api, cfg):
    """Ruleset, your-faction houses and neutral houses. A ruleset can have several of each
    (one per group of realms) with the same name; until GO_FACTION_HOUSE_ID /
    GO_NEUTRAL_HOUSE_ID say which is yours, all of them are collected and your PC picks
    the one whose prices match your own scans (cloud_sync.pick_house)."""
    rs = cfg["ruleset_id"]
    if not rs:
        rulesets = fa.find_list(api.get("/data/wow/ruleset/index"), "rulesets", "results")
        pvp = [r for r in rulesets if "pvp" in fa.name_of(r).lower() and "role" not in fa.name_of(r).lower()]
        rs = str(pvp[0]["id"]) if pvp else "1"
    data = api.get(cfg["houses_path"].format(ruleset=rs), allow_404=True) or {}
    houses = [(str(h.get("id")), fa.name_of(h)) for h in fa.find_list(data, "auctions", "auction_houses", "houses")]
    faction = cfg["faction"].lower()
    facs = [cfg["faction_house_id"]] if cfg["faction_house_id"] else [h for h, n in houses if faction in n.lower()]
    neus = [cfg["neutral_house_id"]] if cfg["neutral_house_id"] else \
        [h for h, n in houses if any(w in n.lower() for w in NEUTRAL_WORDS)]
    if not facs:
        sys.exit(f"No {cfg['faction']} auction house found in ruleset {rs}: {houses}")
    return rs, facs, neus, dict(houses)


def fingerprint(payloads):
    """Short summary of a house's listings: changes whenever Blizzard publishes new data."""
    ids = sorted(aid for aid, _, _, _, _ in fa.normalise(payloads))
    h = hashlib.sha1(",".join(map(str, ids)).encode()).hexdigest()[:16]
    return f"{len(ids)}:{h}"


def collect(api, cfg, db, now=None):
    """One hour's snapshot. Returns the snapshot dict (also cleared from the state file)."""
    now = now or int(time.time())
    rs, facs, neus, names = candidates(api, cfg)
    if len(facs) > 1:
        print(f"  {len(facs)} {cfg['faction']} houses ({', '.join(facs)}): collecting all of them until "
              f"GO_FACTION_HOUSE_ID is set (your PC's companion tells you which is yours)")
    fac = facs[0] if len(facs) == 1 else None
    neu = neus[0] if len(neus) == 1 else None
    # Several houses: keep only the items GoldOracle tracks (and anything that sold), so a
    # day of snapshots stays small. One house: every item.
    everything = Everything()
    if len(facs) + len(neus) > 2:
        everything = fa.interest_ids({"addon_dir": cfg.get("repo_dir", "."), "wtf_dir": "/nonexistent"}) or everything
    # Blizzard publishes new auction data about once an hour. Download every house first and
    # stop here if none changed since the last run (a run at :30 then costs nothing and
    # never records a duplicate hour with "0 sold").
    fetched, changed = [], False
    for house in facs + neus:
        if not house:
            continue
        payloads = [api.get(p.format(ruleset=rs, house=house), allow_404=True)
                    for p in (cfg["auctions_path"], cfg["commodities_path"])]
        fp = fingerprint(payloads)
        old = db.execute("SELECT v FROM meta WHERE k=?", (f"fp_{house}",)).fetchone()
        if not old or old[0] != fp:
            changed = True
        fetched.append((house, payloads, fp))
    if fetched and not changed:
        return None
    for house, payloads, fp in fetched:
        db.execute("INSERT OR REPLACE INTO meta VALUES (?,?)", (f"fp_{house}", fp))
        if any(payloads):
            # your own house: every item (tooltip prices for anything); other houses: tracked items
            keep = Everything() if house == fac else everything
            n, sold, gap = fa.record_house(db, house, list(fa.normalise(payloads)), now, keep)
            print(f"  house {names.get(house, house)}: {n} listings, ~{sold} units sold since last run")
            d = fa.SALES_DEBUG
            print(f"    sales check: gap {d.get('gap')} s, last run's listings {d.get('prev')}, still there {d.get('kept')}, "
                  f"gone by time left {d.get('vanished')}, reposted {d.get('reposted', 0)}, stacks shrunk {d.get('shrunk')}, "
                  f"items compared by amount {d.get('by_amount')} ({d.get('by_amount_units')} units), "
                  f"time left now {d.get('tl_now')}")
    leads = fa.record_leads(api, cfg, db, now, everything)
    snap = {
        "v": 2, "ts": now, "region": cfg["region"], "rs": rs, "fac": fac, "neu": neu,
        "facs": facs, "neus": neus,
        "names": names, "leads": [list(x) for x in leads],
        "snap": [list(r) for r in db.execute("SELECT house, item, minp, mkt, qty, n FROM snap WHERE ts=?", (now,))],
        "sold": [list(r) for r in db.execute("SELECT house, item, qty, value FROM sold WHERE ts=?", (now,))],
        "cover": [list(r) for r in db.execute("SELECT house, gap FROM sales_cover WHERE ts=?", (now,))]
                 if db.execute("SELECT name FROM sqlite_master WHERE name='sales_cover'").fetchone() else [],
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
    if snap is None:
        db.commit()
        print("No new auction data from Blizzard since the last run: nothing to do this time.")
        return
    with gzip.open(args.out, "wt", encoding="utf-8") as fh:
        json.dump(snap, fh, separators=(",", ":"))
    print(f"snapshot: {len(snap['snap'])} item prices, {len(snap['sold'])} items sold, "
          f"{os.path.getsize(args.out) // 1024} KB")


if __name__ == "__main__":
    main()
