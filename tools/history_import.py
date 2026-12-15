"""
Past auction prices for GoldOracle, from Umbral Market's free WoW: Forever price API.

Blizzard's auction data only ever shows the auction house as it is right now, so the
companion's own history starts the day you first ran it. Umbral Market has read every
Forever auction house about once an hour since launch and serves daily prices for every
item in one house in a single download. This module downloads that ONCE and keeps the
last 35 days, so charts and forecasts have about a month of history from before you
started. After that the companion's own hourly data takes over; nothing is downloaded
again unless you run fetch_auctions.py --import-history.

Data by Umbral Market - https://umbralmarket.com/forever
Their terms: show that credit wherever the prices are shown (the addon does, in its
Settings window and on charts that use these prices), and don't resell the data or
republish it as your own price feed.
"""
import gzip
import json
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
    last = db.execute("SELECT v FROM meta WHERE k='umbral_last'").fetchone()
    if last and not force:
        return None
    region = cfg["region"]
    house = db.execute("SELECT v FROM meta WHERE k='umbral_house'").fetchone()
    if house:
        house = house[0]
    else:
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
