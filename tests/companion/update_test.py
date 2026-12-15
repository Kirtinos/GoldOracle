"""Updater test: fake GitHub serves a newer version; the user's generated files and config must survive."""
import io, os, subprocess, sys, tempfile, zipfile
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import update_addon as up

tmp = tempfile.mkdtemp()
addon = os.path.join(tmp, "GoldOracle")
os.makedirs(os.path.join(addon, "tools"))
open(os.path.join(addon, "GoldOracle_Forever.toc"), "w").write("## Interface: 16001\n## Version: 0.11.0\n")
open(os.path.join(addon, "NewsData.lua"), "w").write("-- MY NEWS\n")
open(os.path.join(addon, "MarketData.lua"), "w").write("-- MY MARKET\n")
open(os.path.join(addon, "OldRemoved.lua"), "w").write("-- gone in the new version\n")
open(os.path.join(addon, "tools", "config.ini"), "w").write("[game]\n")

# a zipball like GitHub's: one top folder containing the repository
blob = subprocess.run(["git", "-C", ROOT, "archive", "--format=zip", "--prefix=Kirtinos-GoldOracle-abc123/", "HEAD"],
                      capture_output=True, check=True).stdout
toc = subprocess.run(["git", "-C", ROOT, "show", "HEAD:GoldOracle_Forever.toc"], capture_output=True, check=True).stdout
import re
NEW = re.search(rb"## Version:\s*(\S+)", toc).group(1).decode()
def fake_api(url, token, raw=False):
    if "contents/GoldOracle_Forever.toc?ref=release" in url:
        return toc
    assert url.endswith("zipball/release"), url
    return blob
up.api = fake_api

cfgdir = tempfile.mkdtemp()
cfg = os.path.join(cfgdir, "config.ini")
open(cfg, "w").write(f"[game]\naddon_dir = {addon}\n[update]\nrepo = Kirtinos/GoldOracle\ngithub_token = x\n")
up.common.find_config = lambda explicit=None: cfg

assert up.check_and_update(cfg) == NEW
assert open(os.path.join(addon, "NewsData.lua")).read() == "-- MY NEWS\n", "news file was overwritten"
assert open(os.path.join(addon, "MarketData.lua")).read() == "-- MY MARKET\n", "market file was overwritten"
assert os.path.exists(os.path.join(addon, "tools", "config.ini")), "config was removed"
assert not os.path.exists(os.path.join(addon, "OldRemoved.lua")), "stale file was kept"
assert not os.path.exists(os.path.join(addon, "tests")), "tests were installed"
assert os.path.exists(os.path.join(addon, "Core.lua"))
# second run: up to date
assert up.check_and_update(cfg) is None
print("update test: ok")
