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
app.SHARED_INI = os.path.join(tmp, "shared.ini")
addon = os.path.join(tmp, "GoldOracle")
os.makedirs(addon)
open(os.path.join(addon, "GoldOracle.toc"), "w").close()
assert app._is_addon_dir(addon)
got = []
def fetch(u):
    got.append(u)
    return app.common.DATA_MARKERS[os.path.basename(u)] + b" = { generated = 1 }"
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

def partial(u):
    if u.endswith("NewsData.lua"):
        raise OSError("test interrupted download")
    return fetch(u).replace(b"generated = 1", b"generated = 2")
app.run_shared(queue.Queue(), addon, url="https://example.invalid/", fetch=partial)
assert b"generated = 1" in open(os.path.join(addon,"MarketData.lua"),"rb").read()
print("partial refresh check: ok")

def mixed_release(url):
    if url == app.DATA_API:
        return _json.dumps({"assets": [{"name": "prices.sha256", "updated_at": "2026-12-19T00:00:00Z"}]}).encode()
    if url.endswith("prices.sha256"):
        return b"bad  MarketData.lua"
    return fetch(url).replace(b"generated = 1", b"generated = 2")
q = queue.Queue()
app.run_shared(q, addon, url="https://example.invalid/", fetch=mixed_release)
assert list(q.queue)[-1] == ("done", False)
assert b"generated = 1" in open(os.path.join(addon, "MarketData.lua"), "rb").read()

from datetime import datetime, timezone
run = {"conclusion": "success", "updated_at": datetime.now(timezone.utc).isoformat(), "jobs_url": "jobs"}
def status_fetch(url):
    if url == "jobs":
        return b'{"jobs":[{"steps":[{"name":"Collect","conclusion":"success"},{"name":"Upload the snapshot","conclusion":"skipped"}]}]}'
    return _json.dumps({"workflow_runs": [run]}).encode()
assert "No new Blizzard" in app.cloud_status(status_fetch)
run["updated_at"] = "2020-01-01T00:00:00Z"
assert "two hours" in app.cloud_status(status_fetch)
run["conclusion"] = "failure"
assert "failed" in app.cloud_status(status_fetch)
print("mixed release and cloud diagnostics: ok")

# Clean Windows install from the same allowlisted bundle as the frozen app.
import pathlib
from unittest.mock import patch
with tempfile.TemporaryDirectory() as work:
    root = pathlib.Path(work)
    wow = root / "Games 100%" / "World of Warcraft"
    addons = wow / "_forever_" / "Interface" / "AddOns"
    addons.mkdir(parents=True)
    target = addons / "GoldOracle"
    for pick in (wow, wow / "_forever_", addons.parent, addons, target):
        assert app.install_target(pick) == str(target)
    assert app.install_target(wow / "_retail_") is None
    assert app.install_target(root) is None
    app.updater.build_bundle(ROOT, root / "starter.zip")
    with patch.object(app.common, "BUNDLE", work), patch.object(app.common, "DATA_DIR", work), \
            patch.object(app, "SHARED_INI", str(root / "shared.ini")):
        version, files = app.updater.addon_files(app.updater.bundled_addon())
        assert not app.updater.KEEP.intersection(files)
        assert all(k.endswith((".toc", ".lua", ".tga", ".xml")) for k in files)
        assert "media/Twilight.tga" in files
        def public(url):
            if url == app.DATA_API:
                return b'{"assets":[{"updated_at":"2026-12-19T06:00:00Z"}]}'
            return fetch(url)
        def interrupted(url):
            if url.endswith("PastPrices.lua"):
                raise OSError("test interrupted download")
            return public(url)
        q = queue.Queue()
        app.run_shared(q, str(target), fetch=interrupted)
        assert list(q.queue)[-1] == ("done", False) and not target.exists()
        q = queue.Queue()
        app.run_shared(q, str(target), fetch=public)
        assert list(q.queue)[-1] == ("done", True), list(q.queue)
        assert app.find_addon_dir() == str(target)
        assert app.updater.installed_version(target) == version
        assert not (root / "config.ini").exists()
        assert all((target / name).is_file() for name in app.SHARED_FILES)
        saves = {}
        for account in ("PlayerOne", "PlayerTwo"):
            sv = wow / "_forever_" / "WTF" / "Account" / account / "SavedVariables" / "GoldOracle.lua"
            sv.parent.mkdir(parents=True)
            saves[sv] = ('GoldOracleDB = { ledger = { owner = "' + account + '" } }').encode()
            sv.write_bytes(saves[sv])
        original = (target / "Core.lua").read_bytes()
        (target / "MarketData.lua").write_text("GoldOracle_Market = { generated = 0 }")
        app.run_shared(queue.Queue(), str(target), fetch=public)
        assert app.market_status(target)[0] == 1
        assert (target / "Core.lua").read_bytes() == original
        for sv, data in saves.items():
            assert sv.read_bytes() == data
            backups = list((root / "backups" / sv.parents[1].name).glob("*.lua"))
            assert len(backups) == 1 and backups[0].read_bytes() == data
print("one-download install, retry and placeholder recovery: ok")

# A left-over config must never opt a new install into the private collector.
with tempfile.TemporaryDirectory() as work:
    legacy = pathlib.Path(work) / "old-settings.ini"
    legacy.write_text("invalid old settings")
    with patch.object(app.common, "CONFIG", str(legacy)), patch.object(app.common, "LEGACY_CONFIG", str(legacy)):
        for frozen in (False, True):
            with patch.object(app.common, "FROZEN", frozen):
                assert app.shared_mode([]) and app.shared_mode(["--minimized"])
                assert not app.shared_mode(["--personal", "--minimized"])
    startup = pathlib.Path(work) / "startup.cmd"
    with patch.object(app, "startup_file", return_value=str(startup)):
        app.set_startup(True)
        assert "--personal" not in startup.read_text()
        app.set_startup(True, personal=True)
        assert "--personal --minimized" in startup.read_text()
    assert legacy.read_text() == "invalid old settings"
print("old settings and startup mode: ok")
