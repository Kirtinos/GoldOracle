"""Companion app: the steps run in order, their output reaches the log, failures are caught,
and the market file is read for the status cards. (No window: tkinter is stubbed.)"""
import os
import queue
import sys
import tempfile
import types

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
for name in ("tkinter", "tkinter.ttk", "tkinter.scrolledtext"):
    sys.modules.setdefault(name, types.ModuleType(name))
sys.modules["tkinter.scrolledtext"].ScrolledText = object
sys.modules["tkinter"].filedialog = types.ModuleType("filedialog")
import companion_app as app  # noqa: E402

calls = []


def fake(name, code=None, boom=False):
    def main():
        calls.append((name, list(sys.argv)))
        print(f"{name} says hello")
        if boom:
            raise RuntimeError("network down")
        if code is not None:
            sys.exit(code)
    return types.SimpleNamespace(main=main)


sys.modules["fetch_news"] = fake("news")
sys.modules["history_import"] = fake("hist", code=0)
sys.modules["fetch_auctions"] = fake("auc", boom=True)
q = queue.Queue()
app.run_steps(q, again=True)
events = []
while not q.empty():
    events.append(q.get())
names = [c[0] for c in calls]
assert names == ["news", "hist", "auc"], names
assert calls[1][1][1:] == ["--again"], calls[1]
logs = [v for k, v in events if k == "log"]
assert "news says hello" in logs and any("network down" in l for l in logs), logs
assert events[-1] == ("done", False), events[-1]

tmp = tempfile.mkdtemp()
with open(os.path.join(tmp, "MarketData.lua"), "w", encoding="utf-8") as fh:
    fh.write("GoldOracle_Market = {\n  generated = 1797442313, region = \"EU\",\n  items = {\n    [13463] = {f={min=1}},\n"
             "    [13468] = {f={min=2}},\n  },\n  all = {\n    [2589]={1,2,3},\n  },\n}\n")
gen, items = app.market_status(tmp)
assert gen == 1797442313 and items == 2, (gen, items)
assert app.market_status(os.path.join(tmp, "nope")) == (None, 0)
# shared mode: download the three files into the addon folder; a bad market file is refused
addon = os.path.join(tmp, "GoldOracle")
os.makedirs(addon)
open(os.path.join(addon, "GoldOracle.toc"), "w").close()
assert app._is_addon_dir(addon)
got = []
def fetch(u):
    got.append(u)
    return b"GoldOracle_Market = { generated = 1 }" if u.endswith("MarketData.lua") else b"-- data"
q = queue.Queue()
app.run_shared(q, addon, url="https://example.invalid/", fetch=fetch)
ev = []
while not q.empty():
    ev.append(q.get())
assert ev[-1] == ("done", True), ev
assert sorted(os.path.basename(u) for u in got if u != app.DATA_API) == sorted(app.SHARED_FILES)
# nothing new published since: no downloads (one small check only)
import json as _json
app.SHARED_INI = os.path.join(tmp, "shared.ini")
stamp = lambda u: _json.dumps({"assets": [{"updated_at": "2026-12-18T06:00:00Z"}]}).encode() if u == app.DATA_API else fetch(u)
app.run_shared(queue.Queue(), addon, url="https://example.invalid/", fetch=stamp)
got.clear()
q2 = queue.Queue()
app.run_shared(q2, addon, url="https://example.invalid/", fetch=stamp)
assert got == [], got
assert open(os.path.join(addon, "MarketData.lua"), "rb").read().startswith(b"GoldOracle_Market")
q = queue.Queue()
app.run_shared(q, addon, url="https://example.invalid/", fetch=lambda u: b"<html>error</html>")
ev = []
while not q.empty():
    ev.append(q.get())
assert ev[-1] == ("done", False)
assert open(os.path.join(addon, "MarketData.lua"), "rb").read().startswith(b"GoldOracle_Market"), "good file was replaced"
print("companion app test: ok")
