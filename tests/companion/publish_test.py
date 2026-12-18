"""Shared data built on GitHub: two hourly snapshots in, the addon's three files out."""
import gzip
import json
import os
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import cloud_publish as cp   # noqa: E402
import fetch_news            # noqa: E402
import history_import        # noqa: E402

history_import.update = lambda *a, **k: None            # no network in tests
fetch_news.fetch_tracker = lambda region: []
fetch_news.fetch_wowhead = lambda feeds=None: []

NOW = 1797336000
tmp = tempfile.mkdtemp()
hist, out = os.path.join(tmp, "hist"), os.path.join(tmp, "out")


def snapshot(ts, price, sold):
    snap = {"v": 2, "ts": ts, "region": "eu", "rs": "1", "fac": "113", "neu": None, "facs": ["113"], "neus": ["2", "3"],
            "names": {"113": "Horde Auction House"}, "leads": [],
            "snap": [["113", 13463, price, price + 50, 400, 20], ["113", 3825, 900, 950, 5, 2], ["2", 13463, price + 9, price, 50, 3]],
            "sold": [["113", 3825, sold, sold * 900], ["113", 13463, 3, 3 * price]],
            "cover": [["113", 3600]]}
    p = os.path.join(tmp, f"snap{ts}.json.gz")
    with gzip.open(p, "wt", encoding="utf-8") as fh:
        json.dump(snap, fh)
    return p


assert cp.build(hist, snapshot(NOW - 3600, 8000, 2), out, ROOT, "eu", "Horde", "pvp")
assert cp.build(hist, snapshot(NOW, 8100, 4), out, ROOT, "eu", "Horde", "pvp")
md = open(os.path.join(out, "MarketData.lua"), encoding="utf-8").read()
assert "[13463] = {f={min=8100" in md, md[:600]           # a tracked item (Dreamfoil) with history
assert "[3825]={900,5,6}" in md, md[-300:]                # every item: price, listed, sold in 24 h
assert "wideTs = {" in md and '[3825]="' in md, "the whole house (Market tab) is in the shared file"
assert '[13463]="' in md[md.index("wide = {"):], "tracked items too"
assert os.path.exists(os.path.join(out, "PastPrices.lua"))
assert os.path.exists(os.path.join(out, "NewsData.lua"))
print("shared data test: ok")
