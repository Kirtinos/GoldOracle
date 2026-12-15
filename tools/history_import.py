"""
Past auction prices for GoldOracle, from Umbral Market's free WoW: Forever price API.

Blizzard's auction data only ever shows the auction house as it is right now, so the
companion's own history starts the day you first ran it. Umbral Market has read every
Forever auction house about once an hour since launch and serves daily prices for every
item in one house in a single download. This module downloads that ONCE and keeps the
last 35 days, so charts and forecasts have about a month of history from before you
started. After that the companion's own hourly data takes over; nothing is downloaded
again unless you ask (python history_import.py --again).

It needs no Battle.net keys: run it on its own (import_past_prices.bat) and it writes
PastPrices.lua into the addon folder. fetch_auctions.py also uses the same data.

Data by Umbral Market - https://umbralmarket.com/forever
Their terms: show that credit wherever the prices are shown (the addon does, in its
Settings window and on charts that use these prices), and don't resell the data or
republish it as your own price feed.
"""
import gzip
import json
import os
import sys
import time
import urllib.request

BASE = "https://umbralmarket.com/api/forever/v1"
UA = "GoldOracle-companion/0.14 (personal WoW: Forever addon helper)"
KEEP_DAYS = 35            # about a month back is enough
CREDIT = "Data by Umbral Market - https://umbralmarket.com/forever"


def _get(path):
    req = urllib.request.Request(BASE + path, headers={"User-Agent": UA, "Accept-Encoding": "gzip",
                                                       "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        raw = r.read()
        if r.headers.get("Content-Encoding") == "gzip":
            raw = gzip.decompress(raw)
    return json.loads(raw.decode("utf-8"))


def setup(db):
    db.executescript("""
    CREATE TABLE IF NOT EXISTS ext_daily (item INTEGER, day INTEGER, minp INTEGER, mkt INTEGER, qty INTEGER,
                                          PRIMARY KEY (item, day));
    """)


def find_house(houses, ruleset, faction):
    """House id for a ruleset slug (normal, pvp, rp, rppvp) and faction (alliance, horde, neutral)."""
    for s in houses.get("sets", []):
        if s.get("ruleset") == ruleset:
            return (s.get("houses") or {}).get(faction.lower())
    return None


def store(db, data, now=None):
    """Save the last KEEP_DAYS of a /history answer. Returns (items, rows) stored."""
    cut = (now or int(time.time())) - KEEP_DAYS * 86400
    days = data.get("days") or []
    fields = data.get("fields") or ["minp", "mkt", "med", "qty"]
    im, ik, iq = fields.index("minp"), fields.index("mkt"), fields.index("qty")
    rows = []
    for sid, per_day in (data.get("items") or {}).items():
        try:
            item = int(sid)
        except ValueError:
            continue
        for day, v in zip(days, per_day or []):
            if v and v[im] and int(day) >= cut:
                rows.append((item, int(day), int(v[im]), int(v[ik] or 0), int(v[iq] or 0)))
    db.executemany("INSERT OR REPLACE INTO ext_daily VALUES (?,?,?,?,?)", rows)
    db.commit()
    return len(data.get("items") or {}), len(rows)


def update(db, cfg, now=None, fetch=_get, force=False):
    """One-time import (again only with force). Returns a status line, or None if nothing was done."""
    if not cfg.get("history_import", True):
        return None
    setup(db)
    now = now or int(time.time())
    region = cfg["region"]
    want = str(cfg["house_id"]) if cfg.get("house_id") else None      # your house, when known
    row = db.execute("SELECT v FROM meta WHERE k='umbral_house'").fetchone()
    switch = bool(want and (not row or row[0] != want))
    last = db.execute("SELECT v FROM meta WHERE k='umbral_last'").fetchone()
    if last and not force and not switch:
        return None
    if switch and row:
        # imported before your house was known, from another house: import yours once
        db.execute("DELETE FROM ext_daily")
        print(f"  past prices: switching to your auction house {want}")
    house = want or (row[0] if row else None)
    if not house:
        house = find_house(fetch(f"/houses?region={region}"), cfg.get("ruleset", "pvp"), cfg["faction"])
        if not house:
            return f"past prices: no {cfg.get('ruleset', 'pvp')} {cfg['faction']} house found at Umbral Market"
    db.execute("INSERT OR REPLACE INTO meta VALUES ('umbral_house', ?)", (str(house),))
    data = fetch(f"/history?region={region}&house={house}")
    items, rows = store(db, data, now)
    db.execute("INSERT OR REPLACE INTO meta VALUES ('umbral_last', ?)", (str(now),))
    db.commit()
    return f"past prices: {items} items, {rows} daily prices (Data by Umbral Market)"


def daily_before(db, item, before):
    """Daily lowest prices older than `before`, as [[midday, price], ...], oldest first."""
    try:
        rows = db.execute("SELECT day + 43200, minp FROM ext_daily WHERE item=? AND day + 43200 < ? ORDER BY day",
                          (item, before)).fetchall()
    except Exception:          # table not there yet: no import has run
        return []
    return [[int(t), int(p)] for t, p in rows]


def coverage(db):
    """(first day, last day) of imported prices, or None."""
    try:
        r = db.execute("SELECT MIN(day), MAX(day) FROM ext_daily").fetchone()
    except Exception:
        return None
    return r if r and r[0] else None


# ------------------------------------------------------------- standalone run

def write_lua(db, addon_dir, ids, now):
    """PastPrices.lua for the addon: daily lowest price per item (items the addon uses)."""
    cov = coverage(db)
    lines = ["-- Written by tools/history_import.py. Do not edit by hand.",
             "-- " + CREDIT,
             "GoldOracle_PastPrices = {",
             f"  generated = {now}, credit = \"Data by Umbral Market\","]
    if cov:
        lines.append(f"  from = {cov[0]}, untilT = {cov[1] + 86400},")
    lines.append("  items = {")
    n = 0
    for iid in sorted(ids):
        pts = daily_before(db, iid, now + 86400)
        if pts:
            lines.append(f"    [{iid}] = {{" + ",".join(f"{{{t},{p}}}" for t, p in pts) + "},")
            n += 1
    lines += ["  },", "}"]
    path = os.path.join(addon_dir, "PastPrices.lua")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    os.replace(tmp, path)
    return n


def main():
    import argparse
    import configparser
    import common
    import fetch_auctions          # only for its database and item list (no Battle.net call)
    ap = argparse.ArgumentParser(description="Download about a month of past WoW: Forever prices once.")
    ap.add_argument("--config", help="config file (default: %%LOCALAPPDATA%%\\GoldOracle\\config.ini)")
    ap.add_argument("--again", action="store_true", help="download again even if it was done before")
    args = ap.parse_args()
    cp = configparser.ConfigParser()
    cp.read(common.find_config(args.config), encoding="utf-8")
    g = lambda s, k, d="": cp.get(s, k, fallback=d).strip()
    cfg = {"region": g("game", "region", "eu").lower(), "faction": g("game", "faction", "Horde"),
           "ruleset": g("game", "ruleset", "pvp").lower(), "addon_dir": g("game", "addon_dir"),
           "wtf_dir": g("game", "wtf_dir"),
           "history_import": g("advanced", "history_import", "on").lower() != "off"}
    if not cfg["addon_dir"] or not os.path.isdir(cfg["addon_dir"]):
        sys.exit(f"addon_dir not found: {cfg['addon_dir'] or '(empty)'} - set it in config.ini, [game] section")
    db = fetch_auctions.open_db()
    now = int(time.time())
    msg = update(db, dict(cfg, history_import=True), now, force=args.again)
    print("  " + (msg or "past prices: already downloaded (use --again to download again)"))
    n = write_lua(db, cfg["addon_dir"], fetch_auctions.interest_ids(cfg), now)
    print(f"  PastPrices.lua written with {n} items. In game: /reload or log in.")
    print("  " + CREDIT)
    if common.backup_saved_variables(cfg["addon_dir"], cfg["wtf_dir"]):
        print(f"  Saved data backed up to {os.path.join(common.ensure_data_dir(), 'backups')}")


if __name__ == "__main__":
    main()
