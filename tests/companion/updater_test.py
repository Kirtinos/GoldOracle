"""Updates: a newer addon from the release is installed without touching the price files or
the tools folder; the same or an older version is left alone."""
import io
import json
import os
import sys
import tempfile
import zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import updater  # noqa: E402


def make_zip(version):
    raw = io.BytesIO()
    with zipfile.ZipFile(raw, "w") as z:
        z.writestr("GoldOracle/GoldOracle.toc", "## Version: " + version)
        z.writestr("GoldOracle/GoldOracle_Forever.toc", "## Version: " + version)
        z.writestr("GoldOracle/Core.lua", f'local _, ns = ...\nns.VERSION = "{version}"\n')
        z.writestr("GoldOracle/Extra7.lua", "-- new file")
        z.writestr("GoldOracle/MarketData.lua", "GoldOracle_Market = {}  -- placeholder")
        z.writestr("GoldOracle/tools/fetch_auctions.py", "# new tools")
        z.writestr("GoldOracle/GoldOracle.lua", "GoldOracleDB = {}")
        z.writestr("GoldOracle/WTF/Account/Test/SavedVariables/GoldOracle.lua", "GoldOracleDB = {}")
        z.writestr("GoldOracle/media/logo.tga", b"\x00\x01")
    return raw.getvalue()


def fetcher(version):
    zipped = make_zip(version)

    def fetch(url, accept=None):
        if url == updater.RELEASE_API:
            return json.dumps({"assets": [{"name": "GoldOracle.zip", "browser_download_url": "zip"}]}).encode()
        assert url == "zip", url
        return zipped
    return fetch


d = tempfile.mkdtemp()
open(os.path.join(d, "GoldOracle.toc"), "w").write("## Version: 0.19.1")
open(os.path.join(d, "Core.lua"), "w").write('ns.VERSION = "0.19.1"')
open(os.path.join(d, "MarketData.lua"), "w").write("REAL PRICES")
os.makedirs(os.path.join(d, "tools"))
open(os.path.join(d, "tools", "fetch_auctions.py"), "w").write("# mine")

logs = []
assert updater.update_addon(d, logs.append, fetcher("0.20.0")) == "0.20.0"
assert updater.installed_version(d) == (0, 20, 0)
assert open(os.path.join(d, "MarketData.lua")).read() == "REAL PRICES", "price files are never replaced"
assert open(os.path.join(d, "tools", "fetch_auctions.py")).read() == "# mine", "tools left alone"
assert os.path.exists(os.path.join(d, "Extra7.lua")) and os.path.exists(os.path.join(d, "media", "logo.tga"))
assert logs and "0.20.0" in logs[0]
assert updater.update_addon(d, logs.append, fetcher("0.20.0")) is None, "same version: nothing"
assert updater.update_addon(d, logs.append, fetcher("0.19.9")) is None, "older: nothing"
assert updater.update_addon(os.path.join(d, "nope"), logs.append, fetcher("9.0")) is None, "not an addon folder"
assert updater.version_of('ns.VERSION = "0.19.10"') > updater.version_of('ns.VERSION = "0.19.9"')
assert updater.app_update_url(fetcher("1.0")) is None, "not the exe: never offers an app update"
assert not os.path.exists(os.path.join(d, "GoldOracle.lua"))
assert not os.path.exists(os.path.join(d, "WTF"))
print("updater test: ok")

from unittest.mock import patch
import common
original_replace = os.replace
def blocked(source, target):
    if str(target).endswith("Core.lua") and os.path.basename(source).startswith("new"):
        raise PermissionError("test locked file")
    original_replace(source, target)

with patch.object(common.os, "replace", blocked):
    try:
        updater.update_addon(d, logs.append, fetcher("0.30.0"))
        raise AssertionError("locked update unexpectedly succeeded")
    except PermissionError:
        pass
assert updater.installed_version(d) == (0, 20, 0)
assert open(os.path.join(d, "GoldOracle.toc")).read() == "## Version: 0.20.0"
assert open(os.path.join(d, "MarketData.lua")).read() == "REAL PRICES"
print("addon rollback check: ok")
