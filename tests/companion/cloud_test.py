"""Cloud collection on GitHub + sync on the PC, with a fake Blizzard and a fake GitHub."""
import gzip
import io
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import fetch_auctions as fa  # noqa: E402
import cloud_collect as cc   # noqa: E402
import cloud_sync as cs      # noqa: E402

NOW = 1797336000
hour = {"n": 0}


class FakeBlizzard:
    """Hour 0: Gromsblood x3 listings + Felcloth. Hour 1: one Gromsblood listing gone (bought)."""
    def get(self, path, allow_404=False):
        if path == "/data/wow/ruleset/index":
            return {"rulesets": [{"id": 7, "name": "PvP"}]}
        if path.endswith("/auctions/index"):
            return {"auctions": [{"id": 113, "name": "Horde Auction House"}, {"id": 114, "name": "Blackwater Auction House"}]}
        if path.endswith("/commodities"):
            return None
        if "/auctions/113" in path:
            a = [{"id": 1, "item": {"id": 8846}, "quantity": 5, "unit_price": 7000, "time_left": "VERY_LONG"},
                 {"id": 2, "item": {"id": 8846}, "quantity": 5, "unit_price": 7200, "time_left": "VERY_LONG"},
                 {"id": 3, "item": {"id": 14256}, "quantity": 2, "unit_price": 30000, "time_left": "LONG"}]
            if hour["n"] == 1:
                a = a[1:]                                  # listing 1 was bought
            return {"auctions": a}
        return {"auctions": []}


env = {"BNET_CLIENT_ID": "x", "BNET_CLIENT_SECRET": "y", "GO_LEAD_MARKETS": ""}
cfg = cc.cfg_from_env(env)
state = cc.open_state(":memory:")
snaps = []
for h in range(2):
    hour["n"] = h
    snaps.append(cc.collect(FakeBlizzard(), cfg, state, NOW + h * 3600))
assert snaps[0]["fac"] == "113" and snaps[0]["neu"] == "114"
assert any(r[1] == 8846 for r in snaps[0]["snap"]), "prices for every item"
assert snaps[1]["sold"] == [["113", 8846, 5, 35000]], snaps[1]["sold"]
assert state.execute("SELECT COUNT(*) FROM snap").fetchone()[0] == 0, "state file stays small"


def zipped(snap):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as z:
        z.writestr("snapshot.json.gz", gzip.compress(json.dumps(snap).encode()))
    return buf.getvalue()


arts = {100 + i: zipped(s) for i, s in enumerate(snaps)}
listing = {"artifacts": [{"id": i, "name": f"market-snapshot-{i}", "expired": False,
                          "archive_download_url": f"https://api.github.com/x/{i}/zip",
                          "created_at": f"2026-12-15T1{i - 100}:17:00Z"} for i in arts]
           + [{"id": 1, "name": "something-else", "expired": False, "archive_download_url": "-", "created_at": ""}]}
get = lambda url, token: listing
download = lambda url, token: arts[int(url.split("/")[-2])]

tmp = tempfile.mkdtemp()
fa.DATA_DIR = tmp
db = fa.open_db()
pc = {"cloud_repo": "Kirtinos/GoldOracle", "cloud_token": "t"}
added, fac, neu, names, leads = cs.sync(db, pc, {8846}, get=get, download=download)
assert added == 2 and fac == "113" and names["113"] == "Horde Auction House"
rows = db.execute("SELECT ts, item FROM snap ORDER BY ts").fetchall()
assert {i for _, i in rows} == {8846}, rows                 # only the items you care about (and sold ones)
assert db.execute("SELECT SUM(qty) FROM sold").fetchone()[0] == 5
assert cs.sync(db, pc, {8846}, get=get, download=download)[0] == 0, "snapshots read once"

# the PC's normal export works from cloud data
os.makedirs(os.path.join(tmp, "addon"))
shutil.copy(os.path.join(ROOT, "Items.lua"), os.path.join(tmp, "addon"))
n = fa.export(db, {"addon_dir": os.path.join(tmp, "addon"), "wtf_dir": "", "region": "eu", "faction": "Horde",
                   "model": False}, fac, neu, names, NOW + 3600, leads)
assert n >= 1 and "8846" in open(os.path.join(tmp, "addon", "MarketData.lua"), encoding="utf-8").read()
print("cloud test: ok")
