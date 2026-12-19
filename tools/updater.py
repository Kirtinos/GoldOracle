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
    current = installed_version(addon_dir)
    bundled = bundled_addon()
    if bundled:
        version, files = addon_files(bundled)
        if version > current:
            return install_version(addon_dir, version, files, log)
    url = release(fetch).get("GoldOracle.zip")
    if not url:
        return None
    version, files = addon_files(fetch(url))
    if version > current:
        return install_version(addon_dir, version, files, log)


def addon_files(payload):
    z = zipfile.ZipFile(io.BytesIO(payload))
    names = z.namelist()
    root = "GoldOracle/" if any(n.startswith("GoldOracle/") for n in names) else ""
    core = root + "Core.lua"
    if core not in names:
        raise ValueError("Missing Core.lua")
    new = version_of(z.read(core).decode("utf-8", "replace"))
    if new == (0,):
        raise ValueError("Missing addon version")
    from pathlib import PureWindowsPath
    files, seen = {}, set()
    for name in names:
        if not name.startswith(root) or name.endswith("/"):
            continue
        rel = name[len(root):]
        key = rel.casefold()
        if PureWindowsPath(rel).anchor or any(x in ("", ".", "..") or x.endswith((" ", ".")) for x in rel.split("/")) or chr(92) in rel or ":" in rel:
            raise ValueError("Unexpected addon path")
        if key in seen:
            raise ValueError("Duplicate addon file")
        seen.add(key)
        if key in {k.casefold() for k in KEEP} or key.startswith(("tools/", "tests/", ".github/")):
            continue
        # Only game code and artwork belong in AddOns. Never import account saves.
        if key == "goldoracle.lua" or not re.fullmatch(
                r"[a-z0-9_]+[.](lua|toc|xml)|media/[a-z0-9_-]+[.](tga|blp)", key):
            continue
        files[rel] = z.read(name)
    for toc in ("GoldOracle.toc", "GoldOracle_Forever.toc"):
        if toc not in files:
            raise ValueError(f"Missing {toc}")
        manifest = files[toc].decode("utf-8-sig")
        if "## Version: " + ".".join(map(str, new)) not in manifest.splitlines():
            raise ValueError("Mismatched addon versions")
        for line in manifest.splitlines():
            target = line.strip()
            if target.endswith(".lua") and target not in KEEP and not files.get(target):
                raise ValueError(f"Missing addon file {target}")
    files["Core.lua"] = files.pop("Core.lua")  # version marker last
    return new, files


def install_version(addon_dir, new, files, log):
    import common
    common.install_batch(addon_dir, files)
    n = len(files)
    text = ".".join(str(x) for x in new)
    log(f"Addon updated to v{text} ({n} files). Restart WoW to load all files.")
    return text



def build_bundle(source, dest):
    """Bundle only the game files. Never package personal settings, history or prices."""
    from pathlib import Path
    root = Path(source)
    names = {"Bindings.xml", "GoldOracle.toc", "GoldOracle_Forever.toc"}
    for toc in ("GoldOracle.toc", "GoldOracle_Forever.toc"):
        for line in (root / toc).read_text(encoding="utf-8-sig").splitlines():
            name = line.strip()
            if re.fullmatch(r"[A-Za-z0-9_]+[.]lua", name) and name not in KEEP:
                names.add(name)
    names.update("media/" + p.name for p in (root / "media").glob("*.tga"))
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        for name in sorted(names):
            z.write(root / name, "GoldOracle/" + name)


def bundled_addon():
    import common
    path = os.path.join(common.BUNDLE, "starter.zip")
    if os.path.isfile(path):
        with open(path, "rb") as fh:
            return fh.read()
    return None


def app_update_url(fetch=_fetch):
    """Download url of a newer GoldOracleCompanion.exe, or None (also when not running as the exe)."""
    if BUILD == "dev" or not getattr(sys, "frozen", False):
        return None
    files = release(fetch)
    if "companion-build.txt" not in files or "GoldOracleCompanion.exe" not in files:
        return None
    latest = fetch(files["companion-build.txt"]).decode("utf-8", "replace").strip()
    return files["GoldOracleCompanion.exe"] if latest and latest != BUILD else None


def apply_app_update(url, fetch=_fetch, personal=False):
    """Download the new exe next to this one, then a tiny script swaps them once this app has
    closed and starts the new one. The caller closes the app right after."""
    exe = sys.executable
    new = exe + ".new"
    with open(new, "wb") as fh:
        fh.write(fetch(url))
    mode = " --personal" if personal else ""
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
                 f'start "" "{exe}"{mode}\r\n'
                 'del "%~f0"\r\n')
    # The new exe must start as a fresh program: PyInstaller passes its own settings (_MEI…,
    # _PYI…) to programs it starts, and the new exe would then look for its files in this
    # app's temporary folder, which is gone once it closes ("Failed to load Python DLL").
    env = {k: v for k, v in os.environ.items() if not k.upper().startswith(("_MEI", "_PYI"))}
    env["PYINSTALLER_RESET_ENVIRONMENT"] = "1"
    subprocess.Popen(["cmd", "/c", script], env=env, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
