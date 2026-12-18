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
