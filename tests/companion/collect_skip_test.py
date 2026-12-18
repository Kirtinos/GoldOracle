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
two = {"auctions": [{"id": 2, "item": {"id": 5}, "quantity": 1, "unit_price": 11, "time_left": "LONG"}]}
assert cc.collect(Api(one), cfg, db, now=1000) is not None, "first run: a snapshot"
assert cc.collect(Api(one), cfg, db, now=2800) is None, "same data at :30: nothing"
snap = cc.collect(Api(two), cfg, db, now=4600)
assert snap is not None and snap["sold"], "new data: a snapshot, and the sale counted across the skipped run"
print("collect skip test: ok")
