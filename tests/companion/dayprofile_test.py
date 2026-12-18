"""Hour-of-day profile: cheapest hour, dearest hour with sales, export format."""
import os
import sqlite3
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import fetch_auctions as fa  # noqa: E402

NOW = 1797336000 - (1797336000 % 86400)
db = sqlite3.connect(":memory:")
db.executescript("""
CREATE TABLE snap (ts INTEGER, house TEXT, item INTEGER, minp INTEGER, mkt INTEGER, qty INTEGER, n INTEGER);
CREATE TABLE sold (ts INTEGER, house TEXT, item INTEGER, qty INTEGER, value INTEGER);
""")
for d in range(6):
    for h in range(24):
        ts = NOW - (6 - d) * 86400 + h * 3600
        price = 10000
        if h in (3, 4):
            price = 8800          # cheapest in the early morning (UTC)
        if h in (18, 19):
            price = 11600         # dearest in the evening
        qty = 900 if h in (3, 4) else 500
        db.execute("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", (ts, "f", 1, price, price, qty, 10))
        sold = 12 if h in (18, 19, 20) else 2
        db.execute("INSERT INTO sold VALUES (?,?,?,?,?)", (ts, "f", 1, sold, sold * price))
p = fa.day_profile(db, "f", 1, NOW)
assert p and p["hd"] >= 4, p
hp = p["hp"]
assert min(range(24), key=lambda h: hp[h]) in (3, 4), hp
assert max(range(24), key=lambda h: hp[h]) in (18, 19), hp
assert p["hq"][3] > p["hq"][10], p["hq"]
assert p["hs"][19] > p["hs"][10], p["hs"]
b = {"min": 10000, "hist": [], **p}
lua = fa.lua_block(b)
assert ",hp={" in lua and ",hs={" in lua and ",hd=" in lua, lua
# too little data: no profile
db2 = sqlite3.connect(":memory:")
db2.executescript("CREATE TABLE snap (ts INTEGER, house TEXT, item INTEGER, minp INTEGER, mkt INTEGER, qty INTEGER, n INTEGER);"
                  "CREATE TABLE sold (ts INTEGER, house TEXT, item INTEGER, qty INTEGER, value INTEGER);")
for h in range(30):
    db2.execute("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", (NOW - h * 3600, "f", 1, 100, 100, 5, 1))
assert fa.day_profile(db2, "f", 1, NOW) is None
# history points carry how many were listed (the chart's volume bars)
lua2 = fa.lua_block({"min": 5, "hist": [[100, 5, 42], [200, 6]]})
assert "hist={{100,5,42},{200,6}}" in lua2, lua2
print("day profile test: ok")


# every item on your house goes into a compact table for tooltips (latest price, listed, sold 24h)
import tempfile  # noqa: E402
tmp = tempfile.mkdtemp()
fa.DATA_DIR = tmp
db4 = fa.open_db()
fa.store_latest(db4, "113", [(2589, 120, 40), (3825, 900, 5), (999, 50, 0)], NOW - 600)
db4.execute("INSERT INTO sold VALUES (?,?,?,?,?)", (NOW - 3600, "113", 3825, 7, 6300))
fa.add_cover(db4, "113", NOW - 3600, 3600)                       # sales were measured for that hour
fa.store_latest(db4, "113", [(2589, 999, 1)], NOW - 7200)        # older snapshot: ignored
cfg = {"region": "eu", "faction": "Horde", "addon_dir": tmp, "wtf_dir": tmp, "model": False}
fa.export(db4, cfg, "113", None, {}, NOW)
out = open(os.path.join(tmp, "MarketData.lua"), encoding="utf-8").read()
assert f"allTs = {NOW - 600}" in out, out[-400:]
assert "[2589]={120,40,0}" in out and "[3825]={900,5,7}" in out and "[999]=" not in out, out[-400:]
print("every-item prices test: ok")

# sales when listing IDs change between snapshots (commodities): counted by price, not by ID
db4.close()
fa.DATA_DIR = tempfile.mkdtemp()
db5 = fa.open_db()
first = [(1, 50, 20, 100, "VERY_LONG"), (2, 50, 20, 110, "VERY_LONG"), (3, 50, 20, 120, "LONG")]
fa.record_house(db5, "113", first, NOW - 3600, {50})
second = [(11, 50, 5, 100, "VERY_LONG"), (12, 50, 20, 110, "VERY_LONG"), (13, 50, 20, 120, "LONG"), (14, 50, 10, 130, "LONG")]
_, sold, _ = fa.record_house(db5, "113", second, NOW, {50})
assert sold == 15, sold             # only the 15 that went at 1s, not all 60 "vanished" listings
# stable IDs still work the usual way
third = [(11, 50, 5, 100, "VERY_LONG"), (12, 50, 18, 110, "VERY_LONG"), (14, 50, 10, 130, "LONG")]
_, sold, _ = fa.record_house(db5, "113", third, NOW + 3600, {50})
assert sold == 22, sold             # 2 from a shrunk stack + 20 from a vanished LONG listing
print("sales with changing IDs test: ok")

# runs far apart (GitHub skips hours): 6 h apart only VERY_LONG listings that vanished count,
# 13 h apart nothing is counted; and without measured hours there's no "sold in 24 h" at all
fa.DATA_DIR = tempfile.mkdtemp()
db6 = fa.open_db()
T0 = NOW - 30 * 3600
fa.record_house(db6, "113", [(1, 60, 10, 100, "VERY_LONG"), (2, 60, 10, 100, "LONG"), (3, 60, 10, 100, "VERY_LONG")], T0, {60})
_, sold, gap = fa.record_house(db6, "113", [(3, 60, 4, 100, "VERY_LONG")], T0 + 6 * 3600, {60})
assert sold == 16, sold              # 10 (VERY_LONG gone) + 6 (stack shrank); the LONG one may have expired
_, sold, _ = fa.record_house(db6, "113", [], T0 + 19 * 3600, {60})
assert sold == 0, sold               # 13 h gap: not measured
assert fa.sales_cover(db6, "113", T0 + 19 * 3600) == 6 * 3600
assert fa.sales_cover(db6, "113", T0 + 40 * 3600) == 0
b = fa.item_block(db6, "113", 60, T0 + 40 * 3600)
assert b is None or "s24" not in b, b
print("sales across long gaps test: ok")
