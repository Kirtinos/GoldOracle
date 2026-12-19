"""GitHub collector: a run that finds the same Blizzard data as last time stops early."""
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import cloud_collect as cc  # noqa: E402
import fetch_auctions as fa  # noqa: E402


class Api:
    def __init__(self, data):
        self.data = data

    def get(self, path, allow_404=False):
        return None if "commodities" in path else self.data


cfg = {"region": "eu", "ruleset_id": "1", "faction": "Horde", "faction_house_id": "113", "neutral_house_id": "",
       "auctions_path": "/a/{ruleset}/{house}", "commodities_path": "/a/{ruleset}/{house}/commodities", "lead_markets": ""}
cc.candidates = lambda api, cfg: ("1", ["113"], [], {"113": "Horde"})
fa.record_leads = lambda *a, **k: []
db = cc.open_state(":memory:")
one = {"auctions": [{"id": 1, "item": {"id": 5}, "quantity": 1, "unit_price": 10, "time_left": "LONG"}]}
two = {"auctions": [{"id": 2, "item": {"id": 5}, "quantity": 3, "unit_price": 11, "time_left": "LONG"}]}   # a different stack: not a repost
assert cc.collect(Api(one), cfg, db, now=1000) is not None, "first run: a snapshot"
assert cc.collect(Api(one), cfg, db, now=2800) is None, "same data at :30: nothing"
snap = cc.collect(Api(two), cfg, db, now=4600)
assert snap is not None and snap["sold"], "new data: a snapshot, and the sale counted across the skipped run"
print("collect skip test: ok")

# a repost (cancel, then the same stack listed again a bit cheaper) isn't a sale
import sqlite3  # noqa: E402
db2 = cc.open_state(":memory:")
a = [(10, 7, 20, 1000, "VERY_LONG"), (11, 7, 5, 1100, "VERY_LONG"), (12, 7, 1, 1200, "LONG")]
fa.record_house(db2, "113", a, 5000, cc.Everything())
b = [(20, 7, 20, 950, "VERY_LONG"),            # listing 10 reposted 5% cheaper
     (11, 7, 5, 1100, "VERY_LONG")]           # listing 12 (1 unit) gone: sold
fa.record_house(db2, "113", b, 8600, cc.Everything())
sold = db2.execute("SELECT SUM(qty) FROM sold WHERE ts=8600").fetchone()[0]
assert sold == 1, sold
print("repost test: ok")
# the same with every listing ID changed (commodities): a stack moved 5% cheaper isn't sold
db3 = cc.open_state(":memory:")
fa.record_house(db3, "113", [(1, 8, 20, 100, "VERY_LONG"), (2, 8, 20, 110, "VERY_LONG"), (3, 8, 20, 120, "LONG")], 5000, cc.Everything())
fa.record_house(db3, "113", [(31, 8, 20, 95, "VERY_LONG"), (32, 8, 20, 110, "VERY_LONG"), (33, 8, 12, 120, "LONG")], 8600, cc.Everything())
sold = db3.execute("SELECT SUM(qty) FROM sold WHERE ts=8600").fetchone()[0]
assert sold == 8, sold            # 8 went at 120; the 20 at 100 just moved to 95
print("repost by amount test: ok")

# A stable day, 90% gone at the jump, stock returning and the new price holding.
import tempfile
with tempfile.TemporaryDirectory() as tmp:
    fa.DATA_DIR = tmp
    history = fa.open_db()
    hour = 3600
    jump = 100 * hour
    now = jump + 2 * hour
    rows = [(jump - i * hour, 100, 100) for i in range(24, 0, -1)]
    rows += [(jump, 150, 10), (jump + hour, 140, 80), (now, 140, 70)]
    sales = {jump: 90}
    assert fa.buyout(rows, sales) == (jump, 100, 150, 90, 140)
    assert not fa.buyout(rows, {jump: 89})
    assert not fa.buyout([(t, p, 9) for t, p, q in rows], {jump: 9})
    late = rows[:-2] + [(jump + k * hour, 150, 10) for k in range(1, 7)]
    assert not fa.buyout(late + [(jump + 7 * hour, 150, 80), (jump + 8 * hour, 150, 70)], sales)
    assert not fa.buyout(rows[:-4] + rows[-3:], sales)  # two-hour gap at the jump
    assert not fa.buyout(rows[:-1], sales)
    assert not fa.buyout(rows[10:], sales)
    for k, price, qty in [(-10, 126, 100), (-3, 149, 10), (-2, 140, 10),
                          (-2, 139, 80), (-1, 139, 80)]:
        bad = rows.copy()
        bad[k] = (bad[k][0], price, qty)
        assert not fa.buyout(bad, sales)
    for t, price, qty in rows:
        fa.store_wide(history, "113", [(5, price, qty)], t)
    history.execute("INSERT INTO sold VALUES (?,?,?,?,?)", (jump, "113", 5, 90, 9000))
    history.execute("INSERT INTO snap VALUES (?,?,?,?,?,?,?)", (jump, "113", 5, 150, 151, 10, 2))
    fa.store_latest(history, "113", [(5, 140, 70), (6, 50, 20)], now)
    history.execute("INSERT INTO meta VALUES ('last_113', ?)", (str(now),))
    b = fa.item_block(history, "113", 5, now)
    assert (b["ts"], b["min"], b["qty"]) == (now, 140, 70)
    assert fa.item_block(history, "113", 6, now)["qty"] == 20
    fa.export(history, dict(addon_dir=tmp, wtf_dir=tmp, region="eu", faction="Horde", model=False),
              "113", None, {}, now)
    with open(os.path.join(tmp, "MarketData.lua"), encoding="utf-8") as file:
        assert "rs={t=360000,base=100,price=150,units=90,relist=140}" in file.read()
    for k in range(48):
        fa.add_cover(history, "113", now - k*hour, hour)
    history.execute("INSERT INTO sold VALUES (?,?,?,?,?)", (now-30*hour, "113", 5, 30, 3000))
    measured = fa.item_block(history, "113", 5, now)
    assert measured["stockRatio"] == .7 and measured["salesRatio"] == 3
    history.execute("INSERT INTO meta VALUES ('umbral_house','113')")
    history.execute("CREATE TABLE ext_daily(item,day,mkt)")
    history.executemany("INSERT INTO ext_daily VALUES (?,?,?)",
                        [(5,(jump//86400-k)*86400,100+k) for k in range(1,32)])
    assert fa.model_block(history, "113", 5, now, [])[0]["bt7"] > 10
    assert fa.model_block(history, "113", 5, now+86400, [])[0] is None
    history.close()
print("buy-out and latest price tests: ok")
