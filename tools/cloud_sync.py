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


def store(db, snap, keep_ids):
    """Add one snapshot. Prices are kept for the items you care about and any that sold;
    sales for every item (they pick the biggest sellers)."""
    ts = int(snap["ts"])
    sold_items = {(h, i) for h, i, _, _ in snap.get("sold", [])}
    db.executemany("INSERT INTO sold VALUES (?,?,?,?,?)", [(ts, h, i, q, v) for h, i, q, v in snap.get("sold", [])])
    db.executemany("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", [
        (ts, h, i, mn, mk, q, n) for h, i, mn, mk, q, n in snap.get("snap", [])
        if i in keep_ids or (h, i) in sold_items])
    for house in (snap.get("fac"), snap.get("neu")):
        if house:
            db.execute("INSERT OR REPLACE INTO meta VALUES (?,?)", (f"last_{house}", str(ts)))
    db.execute("INSERT OR REPLACE INTO meta VALUES ('cloud_houses', ?)", (json.dumps(
        {"fac": snap.get("fac"), "neu": snap.get("neu"), "names": snap.get("names", {}),
         "leads": snap.get("leads", []), "ts": ts}),))


def sync(db, cfg, keep_ids, get=_gh, download=_download):
    """Download snapshots not seen yet. Returns (added, fac, neu, names, leads) from the
    newest snapshot (names and houses for the export), or raises if nothing is known yet."""
    db.execute("CREATE TABLE IF NOT EXISTS cloud_seen (id INTEGER PRIMARY KEY, ts INTEGER)")
    repo, token = cfg["cloud_repo"], cfg["cloud_token"]
    added = 0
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
    return added, h["fac"], h["neu"], h["names"], [tuple(x) for x in h["leads"]]
