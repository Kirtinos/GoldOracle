#!/usr/bin/env python3
"""
GoldOracle market fetcher.

Downloads WoW: Forever auction data from Blizzard's Game Data API (your faction's
auction house and the neutral Blackwater house) once an hour, keeps its own history
in %LOCALAPPDATA%/GoldOracle/market.sqlite, estimates how fast each item sells, and writes
MarketData.lua into the addon. The addon loads it at login or /reload.

Sales are estimated by comparing hourly snapshots: a listing that disappears while
it still had hours left was most likely bought. Cancelled listings look the same,
so heavily undercut items read a little high.

Needs Python 3.8+ (standard library only) and a free Battle.net API client.
See the README for setup. Run once with --discover to check the connection.

The Forever endpoints are not officially documented. They follow what the
community has mapped (namespace dynamic-forever-{region}, /data/wow/ruleset/...).
If Blizzard changes them, adjust the [advanced] section of config.ini.
"""
import argparse
import base64
import configparser
import glob
import json
import os
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import model as fmodel  # noqa: E402  (forecasting model, same folder)
import common           # noqa: E402  (paths outside the addon folder)
import history_import   # noqa: E402  (one-time import of the last month of prices)
import cloud_sync       # noqa: E402  (hourly snapshots collected on GitHub)

HERE = os.path.dirname(os.path.abspath(__file__))
# All history lives outside the AddOns folder, so addon updates never touch it.
DATA_DIR = common.DATA_DIR
UA = "GoldOracle-market/0.3 (personal WoW addon helper)"
LONG_LEFT = ("LONG", "VERY_LONG")      # listings that can't have expired within an hour
# Snapshots further apart than SALES_GAP aren't compared at all. Between 2 h and that, only
# listings that had 12 h or more left (VERY_LONG) count when they vanish: they can't have run out.
SALES_GAP = 12 * 3600


def add_cover(db, house, ts, gap):
    """Remember that sales were measured for `gap` seconds before `ts` (see sales_cover)."""
    db.execute("CREATE TABLE IF NOT EXISTS sales_cover (house TEXT, ts INTEGER, gap INTEGER)")
    db.execute("INSERT INTO sales_cover VALUES (?,?,?)", (house, int(ts), int(gap)))
    db.execute("DELETE FROM sales_cover WHERE ts < ?", (int(ts) - KEEP_DAYS * 86400,))


def sales_cover(db, house, now, span=86400):
    """Seconds of the last `span` in which sales were measured on a house (0 = no idea)."""
    db.execute("CREATE TABLE IF NOT EXISTS sales_cover (house TEXT, ts INTEGER, gap INTEGER)")
    rows = db.execute("SELECT ts, gap FROM sales_cover WHERE house=? AND ts>=?", (house, now - span)).fetchall()
    return sum(min(g, t - (now - span)) for t, g in rows)
KEEP_DAYS = 30                          # the model needs a few weeks of history
OWN_HOUSE = {}                          # your faction house: the Market tab covers it whole
SALES_DEBUG = {}                        # what the last record_house saw (printed in GitHub's log)
TOP_EXTRA = 200                         # also export the 200 biggest sellers by gold


# ---------------------------------------------------------------- config / http

def load_config(path):
    cp = configparser.ConfigParser()
    if not cp.read(path, encoding="utf-8"):
        sys.exit(f"Config not found: {path}")
    g = lambda s, k, d="": cp.get(s, k, fallback=d).strip()
    cfg = {
        "client_id": g("battlenet", "client_id"),
        "client_secret": g("battlenet", "client_secret"),
        "region": g("game", "region", "eu").lower(),
        "faction": g("game", "faction", "Horde"),
        "addon_dir": g("game", "addon_dir"),
        "wtf_dir": g("game", "wtf_dir"),
        "ruleset_id": g("advanced", "ruleset_id"),
        "faction_house_id": g("advanced", "faction_house_id"),
        "neutral_house_id": g("advanced", "neutral_house_id"),
        "namespace": g("advanced", "namespace", "dynamic-forever-{region}"),
        "locale": g("advanced", "locale", "en_GB"),
        "auctions_path": g("advanced", "auctions_path", "/data/wow/ruleset/{ruleset}/auctions/{house}"),
        "commodities_path": g("advanced", "commodities_path", "/data/wow/ruleset/{ruleset}/auctions/{house}/commodities"),
        "houses_path": g("advanced", "houses_path", "/data/wow/ruleset/{ruleset}/auctions/index"),
        # Other markets watched for early moves: region:ruleset:faction, comma separated ("" = none)
        "lead_markets": g("advanced", "lead_markets", "us:pvp:horde"),
        "model": g("advanced", "model", "on").lower() != "off",
        # one-time import of about a month of past prices (Data by Umbral Market)
        "history_import": g("advanced", "history_import", "on").lower() != "off",
        "ruleset": g("game", "ruleset", "pvp").lower(),
        # prices collected every hour on GitHub, even while the PC is off (see the README)
        "cloud": g("cloud", "enabled", "off").lower() in ("on", "yes", "true", "1"),
        "cloud_repo": g("cloud", "repo", "Kirtinos/GoldOracle"),
        "cloud_token": g("cloud", "github_token"),
        "cloud_faction": g("cloud", "faction_house_id"),
        "cloud_neutral": g("cloud", "neutral_house_id"),
    }
    cfg["namespace"] = cfg["namespace"].format(region=cfg["region"])
    if cfg["cloud"]:
        if not cfg["cloud_token"]:
            sys.exit("[cloud] is on but github_token is empty in config.ini. See the README.")
    elif not cfg["client_id"] or not cfg["client_secret"]:
        sys.exit("client_id and client_secret are empty in config.ini. See the README for how to get them.")
    return cfg


class Api:
    def __init__(self, cfg, region=None, token_from=None):
        self.cfg = dict(cfg)
        if region:
            self.cfg["region"] = region
            self.cfg["namespace"] = f"dynamic-forever-{region}"
            self.cfg["locale"] = "en_US" if region == "us" else cfg["locale"]
        self.base = f"https://{self.cfg['region']}.api.blizzard.com"
        self.token = token_from.token if token_from else None

    def _token(self):
        auth = base64.b64encode(f"{self.cfg['client_id']}:{self.cfg['client_secret']}".encode()).decode()
        req = urllib.request.Request(
            "https://oauth.battle.net/token", data=b"grant_type=client_credentials",
            headers={"Authorization": f"Basic {auth}", "User-Agent": UA,
                     "Content-Type": "application/x-www-form-urlencoded"})
        with urllib.request.urlopen(req, timeout=30) as r:
            self.token = json.loads(r.read().decode())["access_token"]

    def get(self, path, allow_404=False):
        if not self.token:
            self._token()
        params = urllib.parse.urlencode({"namespace": self.cfg["namespace"], "locale": self.cfg["locale"]})
        url = f"{self.base}{path}?{params}"
        for attempt in range(3):
            req = urllib.request.Request(url, headers={"Authorization": f"Bearer {self.token}", "User-Agent": UA})
            try:
                with urllib.request.urlopen(req, timeout=180) as r:
                    return json.loads(r.read().decode("utf-8"))
            except urllib.error.HTTPError as e:
                if e.code == 404 and allow_404:
                    return None
                if e.code == 401 and attempt == 0:
                    self._token(); continue
                if e.code == 429:
                    time.sleep(5 * (attempt + 1)); continue
                raise RuntimeError(f"HTTP {e.code} for {path}") from e
        raise RuntimeError(f"Gave up on {path}")


# ---------------------------------------------------------------- discovery

def find_list(obj, *keys):
    for k in keys:
        if isinstance(obj, dict) and isinstance(obj.get(k), list):
            return obj[k]
    return obj if isinstance(obj, list) else []


def name_of(x):
    n = x.get("name")
    if isinstance(n, dict):  # localized names come back as {en_GB: ...} without a locale
        n = n.get("en_GB") or n.get("en_US") or next(iter(n.values()), "")
    return n or ""


def discover(api, cfg, verbose=False):
    rs = cfg["ruleset_id"]
    if not rs:
        idx = api.get("/data/wow/ruleset/index")
        rulesets = find_list(idx, "rulesets", "results")
        if verbose:
            print("Rulesets:", [(r.get("id"), name_of(r)) for r in rulesets])
        pvp = [r for r in rulesets if "pvp" in name_of(r).lower() and "role" not in name_of(r).lower()]
        rs = str(pvp[0]["id"]) if pvp else "1"
    houses = []
    data = api.get(cfg["houses_path"].format(ruleset=rs), allow_404=True)
    if data:
        houses = [(str(h.get("id")), name_of(h)) for h in find_list(data, "auctions", "auction_houses", "houses")]
    if verbose:
        print(f"Using ruleset {rs}. Auction houses:")
        for hid, hname in houses:
            print(f"  {hid:>6}  {hname}")
    fac = cfg["faction_house_id"]
    neu = cfg["neutral_house_id"]
    faction = cfg["faction"].lower()
    if not fac:
        m = [h for h in houses if faction in h[1].lower()]
        if len(m) == 1:
            fac = m[0][0]
        elif len(m) > 1:
            sys.exit(f"Several {cfg['faction']} houses found: {m}. Put the one you use in "
                     f"config.ini as faction_house_id (run --discover to see them all).")
    if not neu:
        m = [h for h in houses if any(w in h[1].lower() for w in ("blackwater", "neutral", "steamwheedle"))]
        if len(m) >= 1:
            neu = m[0][0]
    if not fac:
        sys.exit("Could not find your faction's auction house. Run with --discover and set faction_house_id.")
    return rs, fac, neu, dict(houses)


RULESET_WORDS = {"pvp": ("pvp", ("role",)), "normal": ("normal", ()), "rp": ("roleplay", ("pvp",)),
                 "rppvp": ("roleplay", ())}


def find_house(api, ruleset_word, faction):
    """House id + label for another market, e.g. ('us', 'pvp', 'horde')."""
    want, avoid = RULESET_WORDS.get(ruleset_word, (ruleset_word, ()))
    rulesets = find_list(api.get("/data/wow/ruleset/index"), "rulesets", "results")
    rs = None
    for r in rulesets:
        n = name_of(r).lower()
        if want in n and not any(a in n for a in avoid) and (ruleset_word != "rppvp" or "pvp" in n):
            rs = str(r["id"]); break
    if not rs:
        return None, None, None
    data = api.get(api.cfg["houses_path"].format(ruleset=rs), allow_404=True)
    for h in find_list(data or {}, "auctions", "auction_houses", "houses"):
        if faction.lower() in name_of(h).lower():
            return rs, str(h.get("id")), name_of(h)
    return rs, None, None


# ---------------------------------------------------------------- snapshots

def normalise(payloads):
    """Yield (auction_id, item_id, qty, unit_price, time_left) from item and commodity payloads."""
    for data in payloads:
        if not data:
            continue
        for a in find_list(data, "auctions"):
            item = a.get("item") or {}
            iid = item.get("id") if isinstance(item, dict) else item
            qty = int(a.get("quantity") or 1)
            unit = a.get("unit_price")
            if unit is None and a.get("buyout"):
                unit = a["buyout"] / max(qty, 1)
            if not iid or not unit or not a.get("id"):
                continue
            yield int(a["id"]), int(iid), qty, int(unit), a.get("time_left", "")


def open_db():
    os.makedirs(DATA_DIR, exist_ok=True)
    db = sqlite3.connect(os.path.join(DATA_DIR, "market.sqlite"))
    db.executescript("""
    CREATE TABLE IF NOT EXISTS prev (house TEXT, aid INTEGER, item INTEGER, qty INTEGER, unit INTEGER, tl TEXT,
                                     PRIMARY KEY (house, aid));
    CREATE TABLE IF NOT EXISTS snap (ts INTEGER, house TEXT, item INTEGER, minp INTEGER, mkt INTEGER,
                                     qty INTEGER, n INTEGER);
    CREATE INDEX IF NOT EXISTS snap_i ON snap(house, item, ts);
    CREATE TABLE IF NOT EXISTS sold (ts INTEGER, house TEXT, item INTEGER, qty INTEGER, value INTEGER);
    CREATE INDEX IF NOT EXISTS sold_i ON sold(house, item, ts);
    CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT);
    CREATE TABLE IF NOT EXISTS latest (house TEXT, item INTEGER, minp INTEGER, qty INTEGER, ts INTEGER,
                                       PRIMARY KEY (house, item));
    """)
    return db


# ---------------------------------------------------------------- whole house (Market tab)
# Every item on your own house, thinned so it stays small: hourly for 2 days, one point per
# 4 hours to 2 weeks, one a day to 30 days. Plus each item's day (which hours are cheap or
# dear, when it sells), learned as running averages so no hourly history is needed for it.
WIDE_HOURLY = 2 * 86400
WIDE_4H = 14 * 86400
WIDE_DAYS = 30 * 86400


def wide_tables(db):
    db.execute("CREATE TABLE IF NOT EXISTS wide (house TEXT, item INTEGER, ts INTEGER, minp INTEGER, qty INTEGER, "
               "PRIMARY KEY (house, item, ts)) WITHOUT ROWID")
    db.execute("CREATE TABLE IF NOT EXISTS hprof (house TEXT, item INTEGER, v TEXT, PRIMARY KEY (house, item)) WITHOUT ROWID")


def store_wide(db, house, rows, ts, sold=None):
    """rows: (item, min, qty) for every item listed now; sold: {item: units sold since last}."""
    wide_tables(db)
    ts = int(ts)
    db.executemany("INSERT OR REPLACE INTO wide VALUES (?,?,?,?,?)",
                   [(house, int(i), ts, int(p), int(q or 0)) for i, p, q in rows if p and p > 0])
    sold = sold or {}
    h = (ts // 3600) % 24
    old = dict(db.execute("SELECT item, v FROM hprof WHERE house=?", (house,)).fetchall())
    out = []
    A, B = 1 / 48, 0.25          # base: ~2 days; each hour of the day: ~4 days (it's seen once a day)
    for i, p, q in rows:
        if not p or p <= 0:
            continue
        e = json.loads(old[i]) if i in old else None
        if not e:
            e = {"b": p, "bq": max(1, q or 1), "hp": [None] * 24, "hq": [None] * 24, "hs": [0.0] * 24, "n": [0] * 24}
        e["b"] = e["b"] * (1 - A) + p * A
        e["bq"] = e["bq"] * (1 - A) + max(1, q or 1) * A
        rp, rq = p / e["b"], max(1, q or 1) / e["bq"]
        e["hp"][h] = rp if e["hp"][h] is None else e["hp"][h] * (1 - B) + rp * B
        e["hq"][h] = rq if e["hq"][h] is None else e["hq"][h] * (1 - B) + rq * B
        e["hs"][h] = e["hs"][h] * (1 - B) + sold.get(i, 0) * B
        e["n"][h] = min(99, e["n"][h] + 1)
        out.append((house, int(i), json.dumps(e, separators=(",", ":"))))
    db.executemany("INSERT OR REPLACE INTO hprof VALUES (?,?,?)", out)


def thin_wide(db, now):
    """Keep the newest point of each 4-hour (then daily) stretch, drop what's older than 30 days."""
    wide_tables(db)
    now = int(now)
    db.execute("DELETE FROM wide WHERE ts < ?", (now - WIDE_DAYS,))
    for lo, hi, step in ((now - WIDE_4H, now - WIDE_HOURLY, 4 * 3600), (now - WIDE_DAYS, now - WIDE_4H, 86400)):
        db.execute("""DELETE FROM wide WHERE ts >= ? AND ts < ? AND (house, item, ts) NOT IN (
                        SELECT house, item, MAX(ts) FROM wide WHERE ts >= ? AND ts < ? GROUP BY house, item, ts / ?)""",
                   (lo, hi, lo, hi, step))


B36 = "0123456789abcdefghijklmnopqrstuvwxyz"


def b36(n):
    n = int(n)
    if n <= 0:
        return "0"
    out = ""
    while n:
        n, r = divmod(n, 36)
        out = B36[r] + out
    return out


def round_sig(v, sig):
    """Keep `sig` significant digits: prices to 4 digits (0.05%), amounts to 2 (smaller file)."""
    v = int(v)
    if v < 10 ** sig:
        return v
    k = 10 ** (len(str(v)) - sig)
    return (v + k // 2) // k * k


def wide_block(db, house, now):
    """Lua lines for every item's thinned history, packed one string per item, on one shared
    time grid: "price;+3;;price|qty;qty;;qty" in base 36, empty = not listed then, "=" = same
    as the point before, "+x"/"-x" = changed by x/2000. The addon unpacks an item only when you open it."""
    wide_tables(db)
    per_t = {}
    for i, t, p, q in db.execute("SELECT item, ts, minp, qty FROM wide WHERE house=? AND ts>=?", (house, now - WIDE_DAYS)):
        per_t.setdefault(i, {})[t] = (p, q)
    # Before our own snapshots: Umbral Market's daily prices (the one-time past-price import),
    # one point at midday for each day before an item's first snapshot. So items show about a
    # month at once instead of only the days since the Market tab came.
    umbral = False
    try:
        for i, day, p, q in db.execute("SELECT item, day, minp, qty FROM ext_daily WHERE day + 43200 >= ?",
                                       (now - WIDE_DAYS,)):
            pts = per_t.setdefault(i, {})
            first = min(pts) if pts else None
            mid = int(day) + 43200
            if p and (first is None or mid < first - 6 * 3600) and mid not in pts:
                pts[mid] = (p, q or 0)
                umbral = True
    except Exception:                 # no past-price import yet
        pass
    grid = sorted({t for pts in per_t.values() for t in pts})
    if not grid:
        return []
    pos = {t: k for k, t in enumerate(grid)}
    per = {i: {pos[t]: v for t, v in pts.items()} for i, pts in per_t.items()}

    def pack(vals, rel):
        """rel: write a change from the point before as "+x"/"-x" in steps of 1/2000 (prices
        move a little at a time, so that's 1-2 characters instead of 4); the addon rebuilds
        each value from the one it rebuilt before, so small rounding never adds up."""
        out, prev = [], None
        for v in vals:
            if v is None:
                out.append(""); prev = None
            elif prev is not None and v == prev:
                out.append("=")
            elif rel and prev:
                d = round((v / prev - 1) * 2000)
                if d != 0 and abs(d) < 1296:
                    out.append(("+" if d > 0 else "-") + b36(abs(d)))
                    prev = int(prev * (1 + d / 2000) + 0.5)
                else:
                    out.append(b36(v)); prev = v
            else:
                out.append(b36(v)); prev = v
        while out and out[-1] == "":
            out.pop()
        return ";".join(out)

    lines = ["  wideTs = {" + ",".join(str(t) for t in grid) + "},", f"  wideUmbral = {'true' if umbral else 'false'},",
             "  wide = {"]
    for i in sorted(per):
        pts = per[i]
        if len(pts) < 2:
            continue
        ps = pack([pts[k][0] if k in pts else None for k in range(len(grid))], True)
        qs = pack([round_sig(pts[k][1], 2) if k in pts else None for k in range(len(grid))], False)
        lines.append(f'    [{i}]="{ps}|{qs}",')
    lines.append("  },")
    # each item's day: hp, hq (x1000), hs (sold per day that hour), days seen
    lines.append("  wideDay = {")
    for i, v in db.execute("SELECT item, v FROM hprof WHERE house=?", (house,)):
        e = json.loads(v)
        days = min(e["n"])
        if days < 4 or any(x is None for x in e["hp"]):
            continue
        hp = ",".join(str(int(round(x * 1000))) for x in e["hp"])
        hq = ",".join(str(int(round((x or 1) * 1000))) for x in e["hq"])
        hs = ",".join(f"{x:.1f}".rstrip("0").rstrip(".") for x in e["hs"])
        lines.append(f'    [{i}]="{hp}|{hq}|{hs}|{days}",')
    lines.append("  },")
    return lines


def store_latest(db, house, rows, ts):
    """The newest snapshot of every item on a house (cheapest price, amount listed): for the
    tooltip's price on items GoldOracle doesn't track. rows: (item, min, qty)."""
    db.execute("CREATE TABLE IF NOT EXISTS latest (house TEXT, item INTEGER, minp INTEGER, qty INTEGER, ts INTEGER, "
               "PRIMARY KEY (house, item))")
    old = db.execute("SELECT MAX(ts) FROM latest WHERE house=?", (house,)).fetchone()[0]
    if old and old > ts:
        return
    db.execute("DELETE FROM latest WHERE house=?", (house,))
    db.executemany("INSERT INTO latest VALUES (?,?,?,?,?)", [(house, i, p, q, ts) for i, p, q in rows])


def market_price(rows):
    """Average unit price of the cheapest 15% of units (ignores silly high listings)."""
    rows = sorted(rows, key=lambda r: r[1])
    total = sum(q for q, _ in rows)
    want = max(1, int(total * 0.15))
    got, value = 0, 0
    for q, p in rows:
        take = min(q, want - got)
        got += take; value += take * p
        if got >= want:
            break
    return int(value / max(got, 1))


def record_house(db, house, listings, ts, keep_ids):
    last_ts = db.execute("SELECT v FROM meta WHERE k=?", (f"last_{house}",)).fetchone()
    gap = ts - int(last_ts[0]) if last_ts else None
    cur = {}
    per_item = {}
    for aid, iid, qty, unit, tl in listings:
        cur[aid] = (iid, qty, unit, tl)
        per_item.setdefault(iid, []).append((qty, unit))

    # Sales: listings that vanished with enough time left that they can't have expired, or
    # stacks that shrank. Close snapshots (under 2 h): LONG and VERY_LONG listings count; up to
    # 12 h apart: only VERY_LONG ones (12 h+ left). Further apart: not measured at all.
    sold = {}
    left_ok = LONG_LEFT if (gap is not None and gap < 2 * 3600) else ("VERY_LONG",)
    dbg = SALES_DEBUG
    dbg.clear()
    dbg.update(gap=gap, prev=0, kept=0, vanished={}, shrunk=0, by_amount=0, by_amount_units=0, tl_now={})
    for v in cur.values():
        dbg["tl_now"][v[3] or "?"] = dbg["tl_now"].get(v[3] or "?", 0) + 1
    if gap is not None and gap < SALES_GAP:
        prev_by_item, prev_ids = {}, set()
        for aid, iid, qty, unit, tl in db.execute("SELECT aid, item, qty, unit, tl FROM prev WHERE house=?", (house,)):
            prev_by_item.setdefault(iid, []).append((aid, qty, unit, tl))
            prev_ids.add(aid)
        new_by_item = {}                 # listings that weren't there last time, per item
        for aid, v in cur.items():
            if aid not in prev_ids:
                new_by_item.setdefault(v[0], {})[aid] = v
        for iid, rows in prev_by_item.items():
            kept = sum(1 for r in rows if r[0] in cur)
            dbg["prev"] += len(rows); dbg["kept"] += kept
            for r in rows:
                if r[0] not in cur:
                    dbg["vanished"][r[3] or "?"] = dbg["vanished"].get(r[3] or "?", 0) + 1
            if len(rows) >= 3 and kept < 0.3 * len(rows) and gap < 3 * 3600:
                dbg["by_amount"] += 1
                # Most listing IDs changed between snapshots (commodities get new IDs): by ID,
                # everything would look sold. Compare the amount listed at each price instead.
                before, after = {}, {}
                for _, qty, unit, _ in rows:
                    before[unit] = before.get(unit, 0) + qty
                for q, unit in per_item.get(iid, []):
                    after[unit] = after.get(unit, 0) + q
                # what left each price, less what turned up a little cheaper (up to 15% under):
                # that's the same stack reposted to undercut, not a sale
                extra = {u: after[u] - before.get(u, 0) for u in after if after[u] > before.get(u, 0)}
                for unit in sorted(before, reverse=True):
                    d = before[unit] - after.get(unit, 0)
                    for u2 in sorted(extra, reverse=True):
                        if d <= 0:
                            break
                        if unit * 0.85 <= u2 < unit and extra[u2] > 0:
                            m = min(d, extra[u2])
                            d -= m; extra[u2] -= m
                            dbg["reposted"] = dbg.get("reposted", 0) + m
                    if d > 0:
                        s = sold.setdefault(iid, [0, 0]); s[0] += d; s[1] += d * unit
                        dbg["by_amount_units"] += d
                continue
            # Reposts aren't sales: someone cancels and lists the same stack again (often a bit
            # cheaper). A vanished listing that a NEW listing of the same amount at about the
            # same price (within 15%) replaces is counted as moved, not sold.
            fresh = {}
            for q2, u2 in [(v[1], v[2]) for a2, v in new_by_item.get(iid, {}).items()]:
                fresh.setdefault(q2, []).append(u2)
            for aid, qty, unit, tl in rows:
                now = cur.get(aid)
                if now is None:
                    if tl in left_ok:
                        same = fresh.get(qty)
                        hit = None
                        for k, u2 in enumerate(same or []):
                            if abs(u2 - unit) <= unit * 0.15:
                                hit = k
                                break
                        if hit is not None:
                            same.pop(hit)
                            dbg["reposted"] = dbg.get("reposted", 0) + 1
                            continue
                        s = sold.setdefault(iid, [0, 0]); s[0] += qty; s[1] += qty * unit
                elif now[1] < qty:
                    dbg["shrunk"] += 1
                    d = qty - now[1]
                    s = sold.setdefault(iid, [0, 0]); s[0] += d; s[1] += d * unit
    db.executemany("INSERT INTO sold VALUES (?,?,?,?,?)",
                   [(ts, house, i, q, v) for i, (q, v) in sold.items()])
    if gap is not None and gap < SALES_GAP:
        add_cover(db, house, ts, gap)

    db.execute("DELETE FROM prev WHERE house=?", (house,))
    db.executemany("INSERT INTO prev VALUES (?,?,?,?,?,?)",
                   [(house, aid, v[0], v[1], v[2], v[3]) for aid, v in cur.items()])
    # Price snapshots only for items you care about or that are selling (keeps the DB small).
    db.executemany("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", [
        (ts, house, iid, min(p for _, p in rows), market_price(rows), sum(q for q, _ in rows), len(rows))
        for iid, rows in per_item.items() if iid in keep_ids or iid in sold])
    allrows = [(iid, min(p for _, p in rows), sum(q for q, _ in rows)) for iid, rows in per_item.items()]
    store_latest(db, house, allrows, ts)
    if house == str(OWN_HOUSE.get("id")):
        store_wide(db, house, allrows, ts, {i: v[0] for i, v in sold.items()})
        thin_wide(db, ts)
    db.execute("INSERT OR REPLACE INTO meta VALUES (?,?)", (f"last_{house}", str(ts)))
    cutoff = ts - KEEP_DAYS * 86400
    db.execute("DELETE FROM snap WHERE ts < ?", (cutoff,))
    db.execute("DELETE FROM sold WHERE ts < ?", (cutoff,))
    db.commit()
    return len(cur), sum(q for q, _ in sold.values()), gap


def record_leads(api, cfg, db, now, keep_ids):
    """Price summaries (your items only) from other markets that often move first."""
    out = []
    for spec in [x.strip() for x in cfg["lead_markets"].split(",") if x.strip()]:
        try:
            region, ruleset_word, faction = spec.lower().split(":")
            lapi = api if region == cfg["region"] else Api(cfg, region=region, token_from=api)
            rs, house, hname = find_house(lapi, ruleset_word, faction)
            if not house:
                print(f"  lead market {spec}: not found"); continue
            payloads = [lapi.get(p.format(ruleset=rs, house=house), allow_404=True)
                        for p in (cfg["auctions_path"], cfg["commodities_path"])]
            per_item = {}
            for aid, iid, qty, unit, tl in normalise(payloads):
                if iid in keep_ids:
                    per_item.setdefault(iid, []).append((qty, unit))
            key = "lead:" + spec
            db.executemany("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", [
                (now, key, iid, min(p for _, p in rows), market_price(rows), sum(q for q, _ in rows), len(rows))
                for iid, rows in per_item.items()])
            db.commit()
            label = f"{region.upper()} {ruleset_word.upper() if ruleset_word == 'pvp' else ruleset_word.title()} {faction.title()}"
            out.append((key, label))
            print(f"  lead market {label}: {len(per_item)} of your items")
        except Exception as e:
            print(f"  lead market {spec} failed: {e}")
    return out


def model_block(db, house, iid, now, leads):
    rows = db.execute("SELECT ts, mkt FROM snap WHERE house=? AND item=? AND ts>=? ORDER BY ts",
                      (house, iid, now - KEEP_DAYS * 86400)).fetchall()
    # Do not extrapolate a stale scan. Use completed imported days while
    # local history is short, with one observed market price per UTC day.
    m = None
    if rows and now - rows[-1][0] <= 12 * 3600:
        owner = db.execute("SELECT v FROM meta WHERE k='umbral_house'").fetchone()
        if owner and str(owner[0]) == str(house) and now - rows[0][0] < 28 * 86400:
            daily = dict(db.execute("SELECT day,mkt FROM ext_daily WHERE item=? AND day>=? AND day<? AND mkt>0",
                                    (iid, now - 42 * 86400, rows[0][0] // 86400 * 86400)))
            if daily and max(daily) >= rows[0][0] - 3 * 86400:
                daily.update((t // 86400 * 86400, price) for t, price in rows if price and price > 0)
                m = fmodel.model_item(sorted(daily.items()), daily=True)
        if not m:
            m = fmodel.model_item(rows)
    best = None
    for key, label in leads:
        lrows = db.execute("SELECT ts, mkt FROM snap WHERE house=? AND item=? AND ts>=?",
                           (key, iid, now - 2 * 86400)).fetchall()
        g = fmodel.lead_gap(rows[-60:] if rows else [], lrows, now)
        if g and (best is None or abs(g[0]) > abs(best[0])):
            best = (g[0], g[1], label)
    return m, best


def lua_model(m):
    parts = []
    for k in ("h1", "h3", "h7", "s1", "s3", "s7", "skill", "hit", "bt", "amp"):
        if k in m:
            parts.append(f"{k}={m[k]}")
    for days in ("1", "3", "7"):
        for prefix in ("method", "skill", "hit", "bt"):
            key = prefix + days
            if key in m:
                parts.append(key + "=" + json.dumps(m[key]))
    for k in ("peak", "trough"):
        if k in m:
            parts.append(f"{k}={{{','.join(str(int(t)) for t in m[k])}}}")
    return "{" + ",".join(parts) + "}"


# ---------------------------------------------------------------- export

def interest_ids(cfg):
    """Items the addon knows about plus your in-game watchlist."""
    ids = set()
    addon = cfg["addon_dir"]
    for fn in ("Items.lua",):
        p = os.path.join(addon, fn)
        if os.path.exists(p):
            with open(p, encoding="utf-8") as f:
                ids.update(int(x) for x in re.findall(r"\[(\d{3,6})\]\s*=", f.read()))
    wtf = cfg["wtf_dir"] or os.path.normpath(os.path.join(addon, "..", "..", "..", "WTF"))
    for sv in glob.glob(os.path.join(wtf, "Account", "*", "SavedVariables", "GoldOracle.lua")):
        with open(sv, encoding="utf-8", errors="replace") as f:
            m = re.search(r'\["watch"\]\s*=\s*\{([^}]*)\}', f.read())
        if m:
            ids.update(int(x) for x in re.findall(r"\[(\d+)\]\s*=\s*true", m.group(1)))
    return ids


def buyout(rows, sold):
    """Hourly (time, cheapest, listed) rows. Return the latest confirmed reset."""
    for i in range(len(rows) - 3, 0, -1):
        t, price, left = rows[i]
        prev, base, qty = rows[i - 1]
        units = sold.get(t, 0)
        if units < 10 or units * 10 < qty * 9 or price * 2 < base * 3:
            continue
        if not 1800 <= t - prev <= 5400:
            continue
        start = i - 1
        while start and rows[start - 1][0] >= t - 86400:
            start -= 1
        if rows[start][0] > t - 86400 + 5400:
            continue
        if any(not 3 * base <= p * 4 <= 5 * base or rows[k+1][0] - ts > 5400
               for k, (ts, p, _) in enumerate(rows[start:i], start)):
            continue
        for j in range(i + 1, len(rows) - 1):
            ts, relist, stock = rows[j]
            if ts - t > 21600 or ts - rows[j-1][0] > 5400 or relist * 5 < base * 7:
                break
            follow, held, _ = rows[j+1]
            if stock > left and follow - ts <= 5400 and held * 5 >= base * 7:
                return t, base, price, units, relist


def refresh_buyouts(db, house, now):
    # Keep confirmed jumps after the hourly data is thinned to four-hour points.
    wide_tables(db)
    db.execute("""CREATE TABLE IF NOT EXISTS buyouts (house TEXT, item INTEGER, ts INTEGER,
                base INTEGER, price INTEGER, units INTEGER, relist INTEGER, PRIMARY KEY(house,item))""")
    db.execute("DELETE FROM buyouts WHERE ts < ?", (now - WIDE_DAYS,))
    candidates = {}
    for iid, t, units in db.execute("SELECT item,ts,qty FROM sold WHERE house=? AND ts>=? AND qty>=10",
                                    (house, now - 86400)):
        candidates.setdefault(iid, {})[t] = units
    for iid, sales in candidates.items():
        rows = db.execute("SELECT ts,minp,qty FROM wide WHERE house=? AND item=? AND ts>=? ORDER BY ts",
                          (house, iid, now - WIDE_HOURLY)).fetchall()
        event = buyout(rows, sales)
        if event:
            db.execute("INSERT OR REPLACE INTO buyouts VALUES (?,?,?,?,?,?,?)", (house, iid, *event))
    return {i: event for i, *event in db.execute(
        "SELECT item,ts,base,price,units,relist FROM buyouts WHERE house=?", (house,))}


def item_block(db, house, iid, now):
    row = db.execute("SELECT minp, mkt, qty, n, ts FROM snap WHERE house=? AND item=? ORDER BY ts DESC LIMIT 1",
                     (house, iid)).fetchone()
    s24 = db.execute("SELECT COALESCE(SUM(qty),0) FROM sold WHERE house=? AND item=? AND ts>=?",
                     (house, iid, now - 86400)).fetchone()[0]
    # How long we have been watching this house (sales need at least two snapshots).
    first = db.execute("SELECT MIN(ts) FROM snap WHERE house=?", (house,)).fetchone()[0]
    s7tot = db.execute("SELECT COALESCE(SUM(qty),0) FROM sold WHERE house=? AND item=? AND ts>=?",
                       (house, iid, now - 7 * 86400)).fetchone()[0]
    days = min(7.0, (now - first) / 86400) if first else 0
    latest = db.execute("SELECT v FROM meta WHERE k=?", (f"last_{house}",)).fetchone()
    hist = db.execute("""SELECT (ts/21600)*21600 AS slot, MIN(minp), CAST(ROUND(AVG(qty)) AS INTEGER) FROM snap
                         WHERE house=? AND item=? AND ts>=?
                         GROUP BY slot ORDER BY slot""", (house, iid, now - 14 * 86400)).fetchall()
    current = db.execute("SELECT minp,qty,ts FROM latest WHERE house=? AND item=?", (house, iid)).fetchone()
    if not row and not s24 and not current:
        return None
    b = {"s24": int(s24)} if sales_cover(db, house, now) > 0 else {}
    # Median of the hourly average sale prices over 7 days: what things actually sell for.
    sales = sorted(r[0] for r in db.execute(
        "SELECT value * 1.0 / qty FROM sold WHERE house=? AND item=? AND ts>=? AND qty>0",
        (house, iid, now - 7 * 86400)))
    if len(sales) >= 3:
        mid = len(sales) // 2
        b["sp"] = int(sales[mid] if len(sales) % 2 else (sales[mid - 1] + sales[mid]) / 2)
    if days >= 0.25:                      # under 6 hours of data the daily rate is too noisy
        b["s7"] = round(s7tot / days, 1)
        b["days"] = round(days, 2)
    if row:
        b.update({"min": row[0], "mkt": row[1], "qty": row[2], "n": row[3], "ts": row[4]})
        if latest and row[4] < int(latest[0]):   # none listed right now: keep the last price
            b["qty"], b["n"] = 0, 0
    if current and (not row or current[2] >= row[4]) and (not latest or current[2] >= int(latest[0])):
        b.update(min=current[0], qty=current[1], ts=current[2])
        if row and current[2] > row[4]:
            b.pop("n", None)
            b.pop("mkt", None)
    # Compare measured sales rates across two well-covered days.
    if current and current[1] and "s24" in b and now - current[2] <= 3 * 3600:
        recent = sales_cover(db, house, now)
        prior = sales_cover(db, house, now, 172800) - recent
        if min(recent, prior) >= 18 * 3600:
            previous = db.execute("SELECT SUM(qty) FROM sold WHERE house=? AND item=? AND ts>=? AND ts<?",
                                  (house, iid, now - 172800, now - 86400)).fetchone()[0]
            stock = db.execute("SELECT qty FROM wide WHERE house=? AND item=? AND ts BETWEEN ? AND ? "
                               "ORDER BY ABS(ts-?) LIMIT 1", (house, iid, now-93600, now-79200, now-86400)).fetchone()
            if previous and previous >= 10 and stock and stock[0] > 0:
                b["stockRatio"] = round(current[1] / stock[0], 3)
                b["salesRatio"] = round(s24 * prior / (previous * recent), 3)
    b["hist"] = [[int(t), int(p), int(q or 0)] for t, p, q in hist]      # time, cheapest, listed
    # older days from the one-time import (Umbral Market), before our own history starts
    first_own = int(hist[0][0]) if hist else now - 14 * 86400
    b["hist"] = history_import.daily_before(db, iid, first_own) + b["hist"]
    # Hours of the week when it sells most (each given as its latest timestamp, so the
    # addon can show it in your local time).
    best = db.execute("""SELECT MAX(ts), SUM(qty) AS q FROM sold WHERE house=? AND item=? AND ts>=?
                         GROUP BY (ts/3600) % 168 HAVING q > 0 ORDER BY q DESC LIMIT 3""",
                      (house, iid, now - 14 * 86400)).fetchall()
    if days >= 3 and best:
        b["best"] = [int(t) for t, _ in best]
    prof = day_profile(db, house, iid, now)
    if prof:
        b.update(prof)
    return b


def _median(v):
    v = sorted(v)
    n = len(v)
    if not n:
        return None
    return v[n // 2] if n % 2 else (v[n // 2 - 1] + v[n // 2]) / 2


def day_profile(db, house, iid, now, days=21):
    """How an item moves through a day, per UTC hour, over up to `days` days:
    hp = cheapest price that hour / that day's median, hq = listed amount / day's median,
    hs = average sold per day in that hour. Needs at least 4 days with most hours seen.
    The addon turns this into the best hours to buy and to sell (in your local time)."""
    rows = db.execute("SELECT ts, minp, qty FROM snap WHERE house=? AND item=? AND ts>=? AND minp>0",
                      (house, iid, now - days * 86400)).fetchall()
    per = {}
    for ts, p, q in rows:
        d, h = ts // 86400, (ts // 3600) % 24
        cell = per.setdefault(d, {}).get(h)
        if cell is None or p < cell[0]:
            per[d][h] = (p, max(q or 0, cell[1] if cell else 0))
    ratios_p = [[] for _ in range(24)]
    ratios_q = [[] for _ in range(24)]
    used = 0
    for d, hours in per.items():
        if len(hours) < 12:
            continue
        mp = _median([v[0] for v in hours.values()])
        mq = _median([v[1] for v in hours.values()])
        if not mp:
            continue
        used += 1
        for h, (p, q) in hours.items():
            ratios_p[h].append(p / mp)
            if mq:
                ratios_q[h].append(q / mq)
    if used < 4:
        return None
    hp = [_median(x) if len(x) >= 3 else None for x in ratios_p]
    hq = [_median(x) if len(x) >= 3 else None for x in ratios_q]
    if sum(v is not None for v in hp) < 18:
        return None

    def fill(v):           # an hour with too few days: the average of its neighbours
        out = list(v)
        for h in range(24):
            if out[h] is None:
                near = [v[(h + k) % 24] for k in (-2, -1, 1, 2) if v[(h + k) % 24] is not None]
                out[h] = sum(near) / len(near) if near else 1.0
        return out
    hp, hq = fill(hp), fill(hq)
    sold = [0.0] * 24
    for ts, q in db.execute("SELECT ts, qty FROM sold WHERE house=? AND item=? AND ts>=?",
                            (house, iid, now - days * 86400)):
        sold[(ts // 3600) % 24] += q or 0
    span = max(1.0, min(days, (now - min(r[0] for r in rows)) / 86400))
    hs = [round(x / span, 1) for x in sold]
    return {"hp": [int(round(x * 1000)) for x in hp], "hq": [int(round(x * 1000)) for x in hq],
            "hs": hs, "hd": used}


def lua_block(b):
    parts = [f"{k}={b[k]}" for k in ("min", "mkt", "qty", "n", "ts", "s24", "s7", "days", "sp", "stockRatio", "salesRatio") if k in b]
    hist = ",".join("{" + ",".join(str(int(x)) for x in pt[:3]) + "}" for pt in b.get("hist", []))
    best = ",".join(str(t) for t in b.get("best", []))
    extra = ("," + b["_extra"]) if b.get("_extra") else ""
    if "rs" in b:
        extra += ",rs={t=%d,base=%d,price=%d,units=%d,relist=%d}" % tuple(b["rs"])
    if "hp" in b:
        extra += ",hp={%s},hq={%s},hs={%s},hd=%d" % (",".join(map(str, b["hp"])), ",".join(map(str, b["hq"])),
                                                     ",".join(f"{x:g}" for x in b["hs"]), b["hd"])
    parts.extend((f"hist={{{hist}}}", f"best={{{best}}}"))
    return "{" + ",".join(parts) + extra + "}"


def export(db, cfg, fac, neu, names, now, leads=()):
    ids = interest_ids(cfg)
    resets = refresh_buyouts(db, fac, now)
    ids.update(resets)
    top = db.execute("""SELECT item FROM sold WHERE house=? AND ts>=? GROUP BY item
                        ORDER BY SUM(value) DESC LIMIT ?""", (fac, now - 86400, TOP_EXTRA)).fetchall()
    ids.update(i for (i,) in top)
    lines = ["-- Written by tools/fetch_auctions.py. Do not edit by hand.",
             "GoldOracle_Market = {",
             f"  generated = {now}, region = \"{cfg['region'].upper()}\", faction = \"{cfg['faction']}\",",
             f"  factionHouse = {json.dumps(names.get(fac, fac))}, neutralHouse = {json.dumps(names.get(neu, neu or ''))},",
             *([f"  umbralFrom = {cov[0]}, umbralUntil = {cov[1] + 86400}, credit = \"Data by Umbral Market\","]
               if (cov := history_import.coverage(db)) else []),
             "  items = {"]
    count = 0
    skills = []
    for iid in sorted(ids):
        f = item_block(db, fac, iid, now)
        if iid in resets:
            f = f or {}
            f["rs"] = resets[iid]
        n = item_block(db, neu, iid, now) if neu else None
        if not f and not n:
            continue
        inner = []
        if f and cfg.get("model", True):
            m, lead = model_block(db, fac, iid, now, leads)
            extra = []
            if m:
                extra.append("m=" + lua_model(m))
                if "skill" in m:
                    skills.append((m["skill"], m["hit"], m["bt"]))
            if lead:
                extra.append(f"lead={{gap={lead[0]:.4f},move={lead[1]:.4f},src={json.dumps(lead[2])}}}")
            if extra:
                f["_extra"] = ",".join(extra)
        if f: inner.append("f=" + lua_block(f))
        if n: inner.append("n=" + lua_block(n))
        lines.append(f"    [{iid}] = {{{','.join(inner)}}},")
        count += 1
    lines.append("  },")
    # every other item on your house: cheapest price, amount listed, sold in 24 h (tooltips)
    lt = db.execute("SELECT MAX(ts) FROM latest WHERE house=?", (fac,)).fetchone()[0]
    if lt and now - lt < 3 * 86400:
        measured = sales_cover(db, fac, now) > 0
        sold24 = dict(db.execute("SELECT item, SUM(qty) FROM sold WHERE house=? AND ts>=? GROUP BY item",
                                 (fac, now - 86400)).fetchall())
        rows = db.execute("SELECT item, minp, qty FROM latest WHERE house=? AND qty>0 ORDER BY item", (fac,)).fetchall()
        lines.append(f"  allTs = {lt},")
        lines.append("  all = {")
        chunk = []
        for iid, p, q in rows:
            chunk.append(f"[{iid}]={{{p},{q},{int(sold24.get(iid, 0))}}}" if measured else f"[{iid}]={{{p},{q}}}")
            if len(chunk) == 40:
                lines.append("    " + ",".join(chunk) + ","); chunk = []
        if chunk:
            lines.append("    " + ",".join(chunk) + ",")
        lines.append("  },")
    lines.extend(wide_block(db, fac, now))
    if skills:
        n = sum(x[2] for x in skills)
        sk = sum(x[0] * x[2] for x in skills) / n
        hit = sum(x[1] * x[2] for x in skills) / n
        lines.append(f"  model = {{ skill = {sk:.3f}, hit = {hit:.3f}, tests = {n}, items = {len(skills)} }},")
    lines.append("}")
    path = os.path.join(cfg["addon_dir"], "MarketData.lua")
    common.publish_data(path, lines)
    return count


# ---------------------------------------------------------------- main

def run_cloud(db, cfg, keep_ids, now):
    """Prices come from the hourly snapshots on GitHub instead of from Blizzard directly."""
    scans = common.addon_prices(cfg["addon_dir"], cfg["wtf_dir"])            # your own in-game scans
    nscans = common.addon_prices(cfg["addon_dir"], cfg["wtf_dir"], "nprices")
    added, fac, neu, names, leads = cloud_sync.sync(db, cfg, keep_ids, scans=scans, nscans=nscans)
    cfg["house_id"] = fac          # the past-price import uses your house
    cutoff = now - KEEP_DAYS * 86400
    db.execute("DELETE FROM snap WHERE ts < ?", (cutoff,))
    db.execute("DELETE FROM sold WHERE ts < ?", (cutoff,))
    db.commit()
    last = db.execute("SELECT MAX(ts) FROM cloud_seen").fetchone()[0]
    age = f"newest from {time.strftime('%d %b %H:%M', time.localtime(last))}" if last else "none yet"
    print(f"  cloud: {added} new hourly snapshot(s) from GitHub ({age})")
    return fac, neu, names, leads


def run_once(api, cfg, verbose):
    db = open_db()
    keep_ids = interest_ids(cfg)
    now = int(time.time())
    if cfg.get("cloud"):
        fac, neu, names, leads = run_cloud(db, cfg, keep_ids, now)
        finish(db, cfg, fac, neu, names, now, leads)
        return
    rs, fac, neu, names = discover(api, cfg, verbose)
    OWN_HOUSE["id"] = str(fac)
    for house, label in ((fac, "faction"), (neu, "neutral")):
        if not house:
            continue
        paths = [cfg["auctions_path"], cfg["commodities_path"]]
        payloads = [api.get(p.format(ruleset=rs, house=house), allow_404=True) for p in paths]
        if not any(payloads):
            print(f"  {label} house {house}: no data (check the paths in config.ini)")
            continue
        n, sold, gap = record_house(db, house, list(normalise(payloads)), now, keep_ids)
        note = "first snapshot, sales start next hour" if gap is None else f"~{sold} units sold since last run"
        print(f"  {label} house {names.get(house, house)}: {n} listings, {note}")
    leads = record_leads(api, cfg, db, now, keep_ids)
    finish(db, cfg, fac, neu, names, now, leads)


def finish(db, cfg, fac, neu, names, now, leads):
    """Past-price import, MarketData.lua for the addon, backup of the saved data."""
    try:
        msg = history_import.update(db, cfg, now, force=cfg.get("force_history", False))
        cfg["force_history"] = False          # --import-history means once, even with --watch
        if msg:
            print("  " + msg)
    except Exception as e:      # the import is optional: never stop the hourly run for it
        print(f"  past prices: import failed ({e}); will try again next run")
    count = export(db, cfg, fac, neu, names, now, leads)
    db.commit()
    try:
        if common.backup_saved_variables(cfg["addon_dir"], cfg["wtf_dir"]):
            print(f"  backed up the addon's saved data to {os.path.join(DATA_DIR, 'backups')}")
    except OSError as e:
        print(f"  backup skipped: {e}")
    print(f"[{time.strftime('%H:%M')}] MarketData.lua written with {count} items. In game: /reload or log in.")


def main():
    ap = argparse.ArgumentParser(description="Fetch WoW: Forever auction data for GoldOracle.")
    ap.add_argument("--config", help="config file (default: %%LOCALAPPDATA%%\\GoldOracle\\config.ini)")
    ap.add_argument("--discover", action="store_true", help="list rulesets and auction houses, then stop")
    ap.add_argument("--watch", type=int, default=0, help="repeat every N minutes")
    ap.add_argument("--import-history", action="store_true",
                    help="download the last month of past prices again (normally done once)")
    args = ap.parse_args()
    cfg = load_config(common.find_config(args.config))
    cfg["force_history"] = args.import_history
    if not os.path.isdir(cfg["addon_dir"]):
        sys.exit(f"addon_dir not found: {cfg['addon_dir']}")
    api = None if cfg["cloud"] else Api(cfg)
    if args.discover and cfg["cloud"]:
        sys.exit("--discover talks to Blizzard directly; with [cloud] on, the GitHub workflow does that.")
    if args.discover:
        discover(api, cfg, verbose=True)
        return
    while True:
        try:
            run_once(api, cfg, verbose=False)
        except Exception as e:
            print(f"Market fetch failed: {e}")
            if not args.watch:
                sys.exit(1)
        if not args.watch:
            break
        time.sleep(args.watch * 60)


if __name__ == "__main__":
    main()
