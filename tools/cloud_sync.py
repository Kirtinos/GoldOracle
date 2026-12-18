"""
GoldOracle cloud sync: downloads the hourly snapshots collected on GitHub
(tools/cloud_collect.py, .github/workflows/collect.yml) and adds them to the companion's
history, so hours when your PC was off aren't missing.

Used by fetch_auctions.py when config.ini has:
    [cloud]
    enabled = on
    repo = Kirtinos/GoldOracle
    github_token = github_pat_...   (fine-grained token: this repository, Actions: Read-only)
Then the PC doesn't fetch from Blizzard itself (that would count sales twice) and needs
no Battle.net keys; those live in the repository's secrets.
"""
import gzip
import io
import json
import math
import urllib.error
import urllib.request
import zipfile

API = "https://api.github.com"
UA = "GoldOracle-companion (cloud sync)"
PREFIX = "market-snapshot-"


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def _gh(url, token, raw=False):
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}", "User-Agent": UA,
                                               "Accept": "application/vnd.github+json",
                                               "X-GitHub-Api-Version": "2022-11-28"})
    with urllib.request.urlopen(req, timeout=60) as r:
        data = r.read()
    return data if raw else json.loads(data.decode("utf-8"))


def _download(url, token):
    """Artifact zip: GitHub answers with a redirect to a signed storage link, which must
    be opened without the GitHub token."""
    opener = urllib.request.build_opener(_NoRedirect)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}", "User-Agent": UA})
    try:
        with opener.open(req, timeout=60) as r:
            return r.read()
    except urllib.error.HTTPError as e:
        if e.code in (301, 302, 303, 307, 308) and e.headers.get("Location"):
            with urllib.request.urlopen(urllib.request.Request(e.headers["Location"], headers={"User-Agent": UA}),
                                        timeout=120) as r:
                return r.read()
        raise


def list_snapshots(repo, token, get=_gh):
    """Snapshot artifacts that still exist, oldest first: [(id, url, created_at)]."""
    out, page = [], 1
    while True:
        data = get(f"{API}/repos/{repo}/actions/artifacts?per_page=100&page={page}", token)
        arts = data.get("artifacts", [])
        for a in arts:
            if a.get("name", "").startswith(PREFIX) and not a.get("expired"):
                out.append((int(a["id"]), a["archive_download_url"], a.get("created_at", "")))
        if len(arts) < 100 or page >= 10:
            break
        page += 1
    out.sort(key=lambda x: (x[2], x[0]))
    return out


def read_snapshot(zip_bytes):
    with zipfile.ZipFile(io.BytesIO(zip_bytes)) as z:
        name = next(n for n in z.namelist() if n.endswith(".json.gz"))
        return json.loads(gzip.decompress(z.read(name)).decode("utf-8"))


def store(db, snap, keep_ids, wide=True):
    """Add one snapshot. Prices are kept for the items you care about and any that sold;
    sales for every item (they pick the biggest sellers)."""
    ts = int(snap["ts"])
    sold_items = {(h, i) for h, i, _, _ in snap.get("sold", [])}
    db.executemany("INSERT INTO sold VALUES (?,?,?,?,?)", [(ts, h, i, q, v) for h, i, q, v in snap.get("sold", [])])
    import fetch_auctions as fa      # here: fetch_auctions imports this module
    for h, gap in snap.get("cover", []):
        fa.add_cover(db, h, ts, gap)
    db.executemany("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", [
        (ts, h, i, mn, mk, q, n) for h, i, mn, mk, q, n in snap.get("snap", [])
        if i in keep_ids or (h, i) in sold_items])
    by_house = {}
    for h, i, mn, mk, q, n in snap.get("snap", []):
        by_house.setdefault(h, []).append((i, mn, q))
    import fetch_auctions as fa      # here: fetch_auctions imports this module
    for h, rows in by_house.items():
        fa.store_latest(db, h, rows, ts)
    facs = snap.get("facs") or ([snap["fac"]] if snap.get("fac") else [])
    neus = snap.get("neus") or ([snap["neu"]] if snap.get("neu") else [])
    # the whole of your faction house, thinned (Market tab)
    sold_by = {}
    for h, i, q, _ in snap.get("sold", []):
        sold_by.setdefault(h, {})[i] = sold_by.get(h, {}).get(i, 0) + (q or 0)
    for h in (facs if wide else []):
        rows = by_house.get(h) or by_house.get(str(h)) or []
        if rows:
            fa.store_wide(db, h, rows, ts, sold_by.get(h, {}))
            fa.thin_wide(db, ts)
    for house in facs + neus:
        db.execute("INSERT OR REPLACE INTO meta VALUES (?,?)", (f"last_{house}", str(ts)))
    db.execute("INSERT OR REPLACE INTO meta VALUES ('cloud_houses', ?)", (json.dumps(
        {"facs": facs, "neus": neus, "names": snap.get("names", {}),
         "leads": snap.get("leads", []), "ts": ts}),))


MATCH_MIN_ITEMS = 4      # items needed in common to decide
MATCH_MAX_DIFF = 0.20    # typical price difference allowed for "this is your house" (20%)


def match_house(db, houses, scans):
    """Which house's prices match your own in-game scans best.
    scans: {item: [(time, price)]} from GoldOracle's save file. Returns (house, score,
    items compared) or (None, ...). Daily midday points (past-price imports) are ignored."""
    best = []
    for house in houses:
        diffs = []
        for item, pts in scans.items():
            for t, p in pts[-20:]:
                if not p or t % 86400 == 43200:
                    continue
                row = db.execute("SELECT minp FROM snap WHERE house=? AND item=? AND ABS(ts - ?) < 5400 "
                                 "ORDER BY ABS(ts - ?) LIMIT 1", (house, item, t, t)).fetchone()
                if row and row[0]:
                    diffs.append(abs(math.log(p / row[0])))
        if len(diffs) >= MATCH_MIN_ITEMS:
            diffs.sort()
            best.append((diffs[len(diffs) // 2], len(diffs), house))
    best.sort()
    if not best:
        return None, None, 0
    score, n, house = best[0]
    clear = score <= MATCH_MAX_DIFF and (len(best) == 1 or best[1][0] >= score * 1.5 + 0.02)
    return (house if clear else None), score, n


def pick_house(db, cfg, kind, houses, scans):
    """Your house among several: the config, then an earlier match, then a new match."""
    if len(houses) == 1:
        return houses[0]
    forced = cfg.get("cloud_" + kind)
    if forced:
        return forced
    row = db.execute("SELECT v FROM meta WHERE k=?", ("my_" + kind,)).fetchone()
    if row and row[0] in houses:
        return row[0]
    house, score, n = match_house(db, houses, scans)
    if house:
        db.execute("INSERT OR REPLACE INTO meta VALUES (?,?)", ("my_" + kind, house))
        db.commit()
        print(f"  cloud: your {'Blackwater' if kind == 'neutral' else 'faction'} auction house is {house} "
              f"(prices of {n} of your scans match within {score * 100:.0f}%)")
    return house


def backfill_wide(db, repo, token, only_ids=None, get=_gh, download=_download):
    """Once: read the hourly snapshots GitHub still keeps (10 days) into the whole-house
    history (Market tab), oldest first, so every item starts with the days before the update.
    only_ids: just these artifacts (the PC: the ones it had already imported); None = all.
    Returns how many snapshots it read."""
    import fetch_auctions as fa      # here: fetch_auctions imports this module
    if db.execute("SELECT 1 FROM meta WHERE k='wide_backfill1'").fetchone():
        return 0
    n = 0
    for aid, url, _ in list_snapshots(repo, token, get):
        if only_ids is not None and aid not in only_ids:
            continue
        try:
            snap = read_snapshot(download(url, token))
        except Exception as e:           # a damaged or vanished one: skip it
            print(f"  backfill: skipped a snapshot ({e})")
            continue
        ts = int(snap["ts"])
        facs = snap.get("facs") or ([snap["fac"]] if snap.get("fac") else [])
        sold_by = {}
        for h, i, q, _ in snap.get("sold", []):
            sold_by.setdefault(h, {})[i] = sold_by.get(h, {}).get(i, 0) + (q or 0)
        for h in facs:
            rows = [(i, mn, q) for hh, i, mn, mk, q, cnt in snap.get("snap", []) if hh == h]
            if rows:
                fa.store_wide(db, h, rows, ts, sold_by.get(h, {}))
        fa.thin_wide(db, ts)
        n += 1
    db.execute("INSERT OR REPLACE INTO meta VALUES ('wide_backfill1', ?)", (str(n),))
    db.commit()
    return n


def sync(db, cfg, keep_ids, get=_gh, download=_download, scans=None, nscans=None):
    """Download snapshots not seen yet. Returns (added, fac, neu, names, leads): your
    houses (worked out from your own scans when the ruleset has several) and names and
    lead markets from the newest snapshot. Raises if nothing is known yet."""
    db.execute("CREATE TABLE IF NOT EXISTS cloud_seen (id INTEGER PRIMARY KEY, ts INTEGER)")
    repo, token = cfg["cloud_repo"], cfg["cloud_token"]
    added = 0
    # once: the snapshots this PC already imported (before the Market tab) into its history
    seen = {i for (i,) in db.execute("SELECT id FROM cloud_seen")}
    if seen:
        try:
            n = backfill_wide(db, repo, token, seen, get, download)
            if n:
                print(f"  cloud: Market tab history filled in from {n} earlier snapshot(s)")
        except Exception as e:           # optional: never stop the run for it
            print(f"  cloud: Market history backfill skipped ({e})")
    else:
        db.execute("INSERT OR REPLACE INTO meta VALUES ('wide_backfill1', '0')")   # new PC: nothing to fill
    for aid, url, _ in list_snapshots(repo, token, get):
        if db.execute("SELECT 1 FROM cloud_seen WHERE id=?", (aid,)).fetchone():
            continue
        try:
            snap = read_snapshot(download(url, token))
        except (zipfile.BadZipFile, StopIteration, ValueError, KeyError) as e:
            print(f"  cloud: skipped a damaged snapshot ({e})")
            db.execute("INSERT OR IGNORE INTO cloud_seen VALUES (?, 0)", (aid,))
            continue
        store(db, snap, keep_ids)
        db.execute("INSERT OR IGNORE INTO cloud_seen VALUES (?,?)", (aid, int(snap["ts"])))
        db.commit()
        added += 1
    row = db.execute("SELECT v FROM meta WHERE k='cloud_houses'").fetchone()
    if not row:
        raise RuntimeError("no snapshots on GitHub yet: check the workflow ran (Actions tab) and its secrets")
    h = json.loads(row[0])
    facs = h.get("facs") or [h["fac"]]
    neus = h.get("neus") or ([h["neu"]] if h.get("neu") else [])
    fac = pick_house(db, cfg, "faction", facs, scans or {})
    neu = pick_house(db, cfg, "neutral", neus, nscans or {}) if neus else None
    if not fac:
        raise RuntimeError(
            f"{len(facs)} {cfg.get('faction', 'faction')} auction houses ({', '.join(facs)}) and not enough of your own "
            "scans to tell which is yours yet. In game: open the auction house, press Price check, log out "
            "(so WoW saves it), then run this again.")
    if len(facs) > 1 and not cfg.get("cloud_faction"):
        print(f"  cloud: to save GitHub minutes, add repository variable GO_FACTION_HOUSE_ID = {fac}"
              + (f" and GO_NEUTRAL_HOUSE_ID = {neu}" if neu and len(neus) > 1 else ""))
    if neus and not neu:
        print("  cloud: Blackwater house not known yet: do one Price check at Blackwater (Booty Bay etc.)"
              " and log out, so its prices can be matched")
    return added, fac, neu, h["names"], [tuple(x) for x in h["leads"]]
