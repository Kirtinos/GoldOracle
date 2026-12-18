"""Whole house (Market tab): every item stored, thinned to hourly/4-hourly/daily, packed small,
and each item's day learned from running averages."""
import os
import re
import sqlite3
import sys
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import fetch_auctions as fa  # noqa: E402

NOW = 1797336000 - (1797336000 % 86400)
db = sqlite3.connect(":memory:")
ITEMS = 40
START = NOW - 30 * 86400
for k in range(30 * 24 + 1):
    ts = START + k * 3600
    h = (ts // 3600) % 24
    rows, sold = [], {}
    for i in range(1, ITEMS + 1):
        base = 10000 + i * 137
        p = int(base * (0.88 if h in (3, 4) else (1.12 if h in (18, 19) else 1.0)))
        rows.append((i, p, 400 + i))
        sold[i] = 9 if h in (18, 19, 20) else 1
    fa.store_wide(db, "f", rows, ts, sold)
    fa.thin_wide(db, ts)

# thinning: about 48 hourly + 72 four-hourly + 16 daily points per item
n = db.execute("SELECT COUNT(*) FROM wide WHERE item=1").fetchone()[0]
assert 120 <= n <= 145, n
recent = db.execute("SELECT COUNT(*) FROM wide WHERE item=1 AND ts > ?", (NOW - 2 * 86400,)).fetchone()[0]
assert recent >= 47, recent
old = db.execute("SELECT COUNT(*) FROM wide WHERE item=1 AND ts < ?", (NOW - 14 * 86400,)).fetchone()[0]
assert old <= 17, old

lines = fa.wide_block(db, "f", NOW)
text = "\n".join(lines)
grid = [int(x) for x in re.search(r"wideTs = \{([^}]*)\}", text).group(1).split(",")]
assert len(grid) == n, (len(grid), n)


def unpack(s):
    out, prev = [], None
    for f in s.split(";"):
        if f == "":
            out.append(None); prev = None
        elif f == "=":
            out.append(prev)
        elif f[0] in "+-":
            d = int(f[1:], 36) * (1 if f[0] == "+" else -1)
            prev = int(prev * (1 + d / 2000) + 0.5); out.append(prev)
        else:
            prev = int(f, 36); out.append(prev)
    return out


m = re.search(r'\[1\]="([^"|]*)\|([^"]*)"', text)
ps, qs = unpack(m.group(1)), unpack(m.group(2))
for k, t in enumerate(grid):
    real = db.execute("SELECT minp, qty FROM wide WHERE item=1 AND ts=?", (t,)).fetchone()
    if real:
        assert ps[k] is not None and abs(ps[k] - real[0]) / real[0] < 0.0006, (ps[k], real)
        assert abs(qs[k] - real[1]) / real[1] < 0.02, (qs[k], real)

# the day: cheapest at 03-04 UTC, dearest at 18-19, most sold 18-20
d = re.search(r'\[1\]="([^"]*)"', text[text.index("wideDay"):]).group(1).split("|")
hp = [int(x) for x in d[0].split(",")]
hs = [float(x) for x in d[2].split(",")]
assert hp.index(min(hp)) in (3, 4), hp
assert hp.index(max(hp)) in (18, 19), hp
assert hs.index(max(hs)) in (18, 19, 20), hs
assert int(d[3]) >= 4

# size and speed for a big house: 12,000 items, thinned 30 days
big = sqlite3.connect(":memory:")
fa.wide_tables(big)
rows = []
grid = sorted(set([NOW - k * 3600 for k in range(48)] + [NOW - 2 * 86400 - k * 4 * 3600 for k in range(72)]
                  + [NOW - 14 * 86400 - k * 86400 for k in range(16)]))
import random
random.seed(1)
for i in range(12000):
    base = random.randint(50, 500000)
    seen = random.random()
    for t in grid:
        if random.random() < 0.35 + 0.6 * seen:       # many items aren't always listed
            drift = 1 + random.choice([0, 0, 0, 0.01, -0.01, 0.03, -0.03])
            base = max(1, int(base * drift))
            rows.append(("f", i, t, base, random.randint(1, 3000)))
big.executemany("INSERT INTO wide VALUES (?,?,?,?,?)", rows)
t0 = time.time()
out = "\n".join(fa.wide_block(big, "f", NOW))
mb = len(out.encode()) / 1e6
print(f"whole house: 12,000 items, {len(grid)} points each at most -> {mb:.1f} MB in {time.time() - t0:.1f} s")
assert mb < 12, mb
print("wide test: ok")

# once: snapshots GitHub still keeps fill the whole-house history (oldest first), then never again
import cloud_sync as cs  # noqa: E402
import gzip, io, json, zipfile  # noqa: E401,E402


def zipped(ts, price):
    snap = {"v": 2, "ts": ts, "facs": ["113"], "neus": [], "snap": [["113", 777, price, price, 50, 3], ["2", 777, 1, 1, 1, 1]],
            "sold": [["113", 777, 4, 4 * price]]}
    raw = io.BytesIO()
    with zipfile.ZipFile(raw, "w") as z:
        z.writestr("snapshot.json.gz", gzip.compress(json.dumps(snap).encode()))
    return raw.getvalue()


arts = {1: zipped(NOW - 7200, 500), 2: zipped(NOW - 3600, 520), 3: zipped(NOW, 530)}
get = lambda url, token: {"artifacts": [{"id": k, "name": "market-snapshot-%d" % k, "archive_download_url": str(k),
                                         "created_at": str(k)} for k in arts]}
dl = lambda url, token: arts[int(url)]
bf = sqlite3.connect(":memory:")
bf.execute("CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT)")
assert cs.backfill_wide(bf, "o/r", "t", {1, 2}, get, dl) == 2       # only the ones already imported
pts = bf.execute("SELECT ts, minp FROM wide WHERE house='113' AND item=777 ORDER BY ts").fetchall()
assert pts == [(NOW - 7200, 500), (NOW - 3600, 520)], pts
assert bf.execute("SELECT COUNT(*) FROM wide WHERE house='2'").fetchone()[0] == 0, "only your own house"
assert cs.backfill_wide(bf, "o/r", "t", None, get, dl) == 0, "once only"
print("backfill test: ok")

# Umbral's daily prices fill in the days before an item's first snapshot
um = sqlite3.connect(":memory:")
fa.wide_tables(um)
um.execute("CREATE TABLE ext_daily (item INTEGER, day INTEGER, minp INTEGER, mkt INTEGER, qty INTEGER, PRIMARY KEY (item, day))")
day0 = NOW - NOW % 86400
for d in range(20, 2, -1):
    um.execute("INSERT INTO ext_daily VALUES (?,?,?,?,?)", (55, day0 - d * 86400, 1000 + d, 1000, 30))
for h in range(48):
    um.execute("INSERT INTO wide VALUES (?,?,?,?,?)", ("f", 55, NOW - h * 3600, 900, 40))
text = "\n".join(fa.wide_block(um, "f", NOW))
grid = [int(x) for x in re.search(r"wideTs = \{([^}]*)\}", text).group(1).split(",")]
assert grid[0] < NOW - 15 * 86400, "a month back, not two days"
assert "wideUmbral = true" in text
ps = unpack(re.search(r'\[55\]="([^"|]*)', text).group(1))
assert ps[0] and abs(ps[0] - 1020) <= 1, ps[:3]
print("umbral fill-in test: ok")
