"""
GoldOracle updates, so nobody has to download things by hand:

- the addon: when the "companion" release has a newer GoldOracle.zip (by the version in its
  Core.lua), its files are copied into the addon folder. The price files (MarketData.lua,
  NewsData.lua, PastPrices.lua) and the tools folder are never touched.
- the app itself (GoldOracleCompanion.exe): when the release has a newer build, the app shows
  an "Update app" button; one click downloads it, swaps the exe and starts it again.
"""
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

RELEASE_API = "https://api.github.com/repos/Kirtinos/GoldOracle/releases/tags/companion"
UA = "GoldOracle-Companion"
KEEP = {"MarketData.lua", "NewsData.lua", "PastPrices.lua"}       # the prices: never replaced

try:
    from build_info import BUILD          # written by the exe's build (the commit it was built from)
except ImportError:
    BUILD = "dev"


def _fetch(url, accept=None):
    h = {"User-Agent": UA}
    if accept:
        h["Accept"] = accept
    with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=60) as r:
        return r.read()


def release(fetch=_fetch):
    """The companion release's files: {name: download url}."""
    data = json.loads(fetch(RELEASE_API, "application/vnd.github+json"))
    return {a["name"]: a["browser_download_url"] for a in data.get("assets", [])}


def version_of(core_text):
    """(0, 19, 1) from Core.lua's ns.VERSION = "0.19.1"; (0,) when there's none."""
    m = re.search(r'ns\.VERSION\s*=\s*"([\d.]+)"', core_text or "")
    return tuple(int(x) for x in m.group(1).split(".")) if m else (0,)


def installed_version(addon_dir):
    try:
        with open(os.path.join(addon_dir, "Core.lua"), encoding="utf-8", errors="replace") as fh:
            return version_of(fh.read())
    except OSError:
        return (0,)


def update_addon(addon_dir, log=print, fetch=_fetch):
    """Install a newer addon from the release. Returns the new version text, or None."""
    if not addon_dir or not os.path.isfile(os.path.join(addon_dir, "GoldOracle.toc")):
        return None
    url = release(fetch).get("GoldOracle.zip")
    if not url:
        return None
    z = zipfile.ZipFile(io.BytesIO(fetch(url)))
    names = z.namelist()
    root = "GoldOracle/" if any(n.startswith("GoldOracle/") for n in names) else ""
    core = root + "Core.lua"
    if core not in names:
        return None
    new = version_of(z.read(core).decode("utf-8", "replace"))
    if new <= installed_version(addon_dir):
        return None
    n = 0
    for name in names:
        rel = name[len(root):]
        if not rel or name.endswith("/") or rel in KEEP or rel.startswith(("tools/", "tests/", ".github/")):
            continue
        dest = os.path.join(addon_dir, *rel.split("/"))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        tmp = dest + ".tmp"
        with open(tmp, "wb") as fh:
            fh.write(z.read(name))
        os.replace(tmp, dest)                     # each file swapped only once it's complete
        n += 1
    text = ".".join(str(x) for x in new)
    log(f"Addon updated to v{text} ({n} files). In game: /reload")
    return text


def app_update_url(fetch=_fetch):
    """Download url of a newer GoldOracleCompanion.exe, or None (also when not running as the exe)."""
    if BUILD == "dev" or not getattr(sys, "frozen", False):
        return None
    files = release(fetch)
    if "companion-build.txt" not in files or "GoldOracleCompanion.exe" not in files:
        return None
    latest = fetch(files["companion-build.txt"]).decode("utf-8", "replace").strip()
    return files["GoldOracleCompanion.exe"] if latest and latest != BUILD else None


def apply_app_update(url, fetch=_fetch):
    """Download the new exe next to this one, then a tiny script swaps them once this app has
    closed and starts the new one. The caller closes the app right after."""
    exe = sys.executable
    new = exe + ".new"
    with open(new, "wb") as fh:
        fh.write(fetch(url))
    script = os.path.join(tempfile.gettempdir(), "goldoracle_update.cmd")
    with open(script, "w", encoding="utf-8") as fh:
        # wait with ping (timeout needs a console window); retry the swap until the old app
        # has let go of its file (up to ~20 s)
        fh.write("@echo off\r\n"
                 "set n=0\r\n"
                 ":retry\r\n"
                 "ping -n 2 127.0.0.1 >nul\r\n"
                 f'move /y "{new}" "{exe}" >nul 2>&1\r\n'
                 f'if exist "{new}" (set /a n+=1 & if %n% lss 20 goto retry)\r\n'
                 "set PYINSTALLER_RESET_ENVIRONMENT=1\r\n"
                 f'start "" "{exe}"\r\n'
                 'del "%~f0"\r\n')
    # The new exe must start as a fresh program: PyInstaller passes its own settings (_MEI…,
    # _PYI…) to programs it starts, and the new exe would then look for its files in this
    # app's temporary folder, which is gone once it closes ("Failed to load Python DLL").
    env = {k: v for k, v in os.environ.items() if not k.upper().startswith(("_MEI", "_PYI"))}
    env["PYINSTALLER_RESET_ENVIRONMENT"] = "1"
    subprocess.Popen(["cmd", "/c", script], env=env, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
