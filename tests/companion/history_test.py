"""One-time import of past prices: right house, last ~month only, downloaded once."""
import os
import sqlite3
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import history_import as hi  # noqa: E402

NOW = 1797336000            # 2026-12-15 12:00 UTC
DAY = 86400
calls = []


def fake(path):
    calls.append(path)
    if path.startswith("/houses"):
        return {"sets": [
            {"set": "B", "ruleset": "normal", "houses": {"alliance": 101, "horde": 102, "neutral": 103}},
            {"set": "C", "ruleset": "pvp", "houses": {"alliance": 111, "horde": 112, "neutral": 113}},
        ]}
    assert path == "/history?region=eu&house=112", path
    days = [NOW - NOW % DAY - i * DAY for i in range(59, -1, -1)]        # 60 days, oldest first
    return {"days": days, "fields": ["minp", "mkt", "med", "qty"],
            "items": {"13463": [[8000 + i, 8100, 8050, 40] for i in range(60)],
                      "8846": [None] * 59 + [[5000, 5100, 5050, 10]]}}


db = sqlite3.connect(":memory:")
db.execute("CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT)")
cfg = {"region": "eu", "faction": "Horde", "ruleset": "pvp", "history_import": True}

msg = hi.update(db, cfg, NOW, fetch=fake)
assert msg and "Umbral Market" in msg, msg
rows = db.execute("SELECT COUNT(*), MIN(day) FROM ext_daily WHERE item=13463").fetchone()
assert rows[0] <= 36 and rows[1] >= NOW - 36 * DAY, rows                # only about the last month
assert db.execute("SELECT COUNT(*) FROM ext_daily WHERE item=8846").fetchone()[0] == 1   # empty days skipped
n = len(calls)
assert hi.update(db, cfg, NOW + 7200, fetch=fake) is None and len(calls) == n           # once only
assert hi.update(db, cfg, NOW + 7200, fetch=fake, force=True) and len(calls) == n + 1   # house id remembered
pts = hi.daily_before(db, 13463, NOW - 14 * DAY)
assert pts and all(t < NOW - 14 * DAY for t, _ in pts) and pts == sorted(pts), pts[:3]
assert hi.coverage(db)
assert hi.update(db, dict(cfg, history_import=False), NOW, fetch=fake, force=True) is None   # can be switched off
print("history import test: ok")

# standalone run writes PastPrices.lua for the addon
import tempfile  # noqa: E402
d = tempfile.mkdtemp()
n = hi.write_lua(db, d, {13463, 8846, 99999}, NOW)
txt = open(os.path.join(d, "PastPrices.lua"), encoding="utf-8").read()
assert n == 2 and "GoldOracle_PastPrices" in txt and "[13463] = {{" in txt and "Data by Umbral Market" in txt, txt[:300]
assert "untilT =" in txt
print("past prices file test: ok")
