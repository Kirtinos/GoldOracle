"""
Shared paths for the GoldOracle companion.

Everything the companion keeps lives OUTSIDE the addon folder, so updating or
reinstalling the addon never touches it:

  %LOCALAPPDATA%\\GoldOracle\\config.ini       your settings and API secret
  %LOCALAPPDATA%\\GoldOracle\\market.sqlite    auction history (weeks of it)
  %LOCALAPPDATA%\\GoldOracle\\news.json        hotfix posts already fetched
  %LOCALAPPDATA%\\GoldOracle\\backups\\        daily copies of the addon's saved data

The addon's own saved data (forecast grades, ledger, prices) is kept by
WoW in WTF\\Account\\<account>\\SavedVariables\\GoldOracle.lua, which an addon update
doesn't touch either. The backups here are extra protection in case that file is
lost or damaged.
"""
import glob
import threading
import os
import shutil
import sys
import time

# Inside GoldOracleCompanion.exe, __file__ points into a temporary folder: use the exe's folder
# (the addon's tools folder), and the copy of config.example.ini packed into the exe.
FROZEN = getattr(sys, "frozen", False)
HERE = os.path.dirname(os.path.abspath(sys.executable if FROZEN else __file__))
BUNDLE = getattr(sys, "_MEIPASS", HERE)
DATA_DIR = os.path.join(os.environ.get("LOCALAPPDATA") or os.path.expanduser("~"), "GoldOracle")
CONFIG = os.path.join(DATA_DIR, "config.ini")
LEGACY_CONFIG = os.path.join(HERE, "config.ini")
KEEP_BACKUPS = 14


def ensure_data_dir():
    os.makedirs(DATA_DIR, exist_ok=True)
    return DATA_DIR


def find_config(explicit=None):
    """Explicit path, else the safe location. Moves an old config out of the addon folder."""
    if explicit and os.path.exists(explicit) and os.path.abspath(explicit) != os.path.abspath(LEGACY_CONFIG):
        return explicit
    ensure_data_dir()
    if not os.path.exists(CONFIG):
        if os.path.exists(LEGACY_CONFIG):
            shutil.copy2(LEGACY_CONFIG, CONFIG)
            print(f"Moved your config.ini to {CONFIG} so addon updates can't delete it.")
        else:
            example = os.path.join(HERE, "config.example.ini")
            if not os.path.exists(example):
                example = os.path.join(BUNDLE, "config.example.ini")
            shutil.copy2(example, CONFIG)
            print(f"Created {CONFIG}. Fill in your Battle.net client ID and secret, then run this again.")
            if sys.platform.startswith("win"):
                try:
                    os.startfile(CONFIG)  # opens it in Notepad
                except OSError:
                    pass
            sys.exit(0)
    return CONFIG


def wtf_dir(addon_dir, configured=""):
    return configured or os.path.normpath(os.path.join(addon_dir, "..", "..", "..", "WTF"))


def saved_variable_files(addon_dir, configured=""):
    return glob.glob(os.path.join(wtf_dir(addon_dir, configured), "Account", "*", "SavedVariables", "GoldOracle.lua"))


def backup_saved_variables(addon_dir, configured=""):
    """One copy per account per day (refreshed when the save file changes); keeps the last 14 days."""
    root = os.path.join(ensure_data_dir(), "backups")
    made = 0
    for sv in saved_variable_files(addon_dir, configured):
        account = os.path.basename(os.path.dirname(os.path.dirname(sv)))
        folder = os.path.join(root, account)
        os.makedirs(folder, exist_ok=True)
        target = os.path.join(folder, time.strftime("GoldOracle-%Y-%m-%d.lua"))
        fresh = not os.path.exists(target) or os.path.getmtime(sv) > os.path.getmtime(target)
        if fresh and os.path.getsize(sv) > 0:
            shutil.copy2(sv, target)
            made += 1
        old = sorted(glob.glob(os.path.join(folder, "GoldOracle-*.lua")))
        for f in old[:-KEEP_BACKUPS]:
            os.remove(f)
    return made


# ------------------------------------------------------------- reading saved data

def read_lua_saved(text, var):
    """Value of one variable in a WoW SavedVariables file (tables, strings, numbers,
    booleans, nil), as Python dicts/strings/numbers. Read-only: never written back."""
    import re
    tok = re.compile(r'\s+|--[^\n]*|"((?:\\.|[^"\\])*)"|(-?(?:\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+|inf|nan))|'
                     r'([A-Za-z_][A-Za-z0-9_]*)|(.)', re.S)
    start = re.search(r'(?m)^' + re.escape(var) + r'\s*=\s*', text)
    if not start:
        return None
    toks, pos = [], start.end()
    for m in tok.finditer(text, pos):
        s, n, w, c = m.group(1), m.group(2), m.group(3), m.group(4)
        if s is not None:
            toks.append(("s", bytes(s, "utf-8").decode("unicode_escape", "replace")))
        elif n is not None:
            toks.append(("n", float(n) if any(x in n for x in ".eEna") else int(n)))
        elif w is not None:
            toks.append(("w", w))
        elif c is not None:
            toks.append(("c", c))
            if c == "\n":
                pass
    i = 0

    def value():
        nonlocal i
        kind, v = toks[i]; i += 1
        if kind in ("s", "n"):
            return v
        if kind == "w":
            return {"true": True, "false": False, "nil": None}.get(v, v)
        if v == "-" and toks[i][0] == "n":          # negative number written with a space
            i += 1
            return -toks[i - 1][1]
        if v != "{":
            raise ValueError(f"unexpected {v!r}")
        out, n = {}, 1
        while toks[i] != ("c", "}"):
            if toks[i] == ("c", "["):
                i += 1
                k = value()
                assert toks[i] == ("c", "]"); i += 1
                assert toks[i] == ("c", "="); i += 1
                out[k] = value()
            elif toks[i][0] == "w" and toks[i + 1] == ("c", "="):
                k = toks[i][1]; i += 2
                out[k] = value()
            else:
                out[n] = value(); n += 1
            if toks[i] in (("c", ","), ("c", ";")):
                i += 1
        i += 1
        return out
    return value()


def addon_prices(addon_dir, configured="", key="prices"):
    """Your in-game scan prices from GoldOracle's save file: {item: [(time, price), ...]}.
    key "nprices" gives the Blackwater (neutral) house scans."""
    out = {}
    for sv in saved_variable_files(addon_dir, configured):
        try:
            with open(sv, encoding="utf-8", errors="replace") as fh:
                db = read_lua_saved(fh.read(), "GoldOracleDB") or {}
        except (OSError, ValueError, AssertionError, IndexError):
            continue
        for item, samples in (db.get(key) or {}).items():
            if isinstance(item, int) and isinstance(samples, dict):
                pts = [(s[1], s[2]) for s in samples.values() if isinstance(s, dict) and 1 in s and 2 in s]
                if pts:
                    out.setdefault(item, []).extend(pts)
    return out

# Publish related files together. Keep the originals until every replacement
# succeeds. A failed rollback leaves its recovery copies on disk.
def install_batch(folder, files):
    from pathlib import Path
    from tempfile import mkdtemp
    root = Path(folder).resolve()
    work = Path(mkdtemp(prefix=".goldoracle-", dir=root))
    replaced = []
    cleanup = True
    try:
        for i, (name, data) in enumerate(files.items()):
            dest = (root / name).resolve()
            if root not in dest.parents or dest != root / name:
                raise ValueError(f"Unexpected destination {name}")
            (work / f"new{i}").write_bytes(data)
            if dest.exists():
                shutil.copy2(dest, work / f"old{i}")
        for i, name in enumerate(files):
            dest = root / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            os.replace(work / f"new{i}", dest)
            replaced.append((dest, work / f"old{i}"))
    except Exception:
        for dest, old in reversed(replaced):
            try:
                if old.exists():
                    os.replace(old, dest)
                else:
                    dest.unlink()
            except OSError:
                cleanup = False
        if not cleanup:
            raise OSError(f"Could not restore every file. Recovery copies are in {work}")
        raise
    finally:
        if cleanup:
            shutil.rmtree(work, ignore_errors=True)


DATA_MARKERS = {"MarketData.lua": b"GoldOracle_Market", "NewsData.lua": b"GoldOracle_ExternalNews",
                "PastPrices.lua": b"GoldOracle_PastPrices"}


def validate_data(files):
    if set(files) != set(DATA_MARKERS):
        raise ValueError("Incomplete refresh. Keeping previous data.")
    for name, data in files.items():
        data.decode("utf-8")
        if DATA_MARKERS[name] + b" = {" not in data[:500] or not data.rstrip().endswith(b"}"):
            raise ValueError(f"Incomplete or invalid {name}")


def install_data(folder, files):
    validate_data(files)
    install_batch(folder, files)


# Command-line scripts publish individually. A companion worker defers all three.
_pending = threading.local()


def publish_data(path, lines):
    data = ("\n".join(lines) + "\n").encode("utf-8")
    batch = getattr(_pending, "batch", None)
    if batch is not None:
        batch[path] = data
    else:
        install_batch(os.path.dirname(path), {os.path.basename(path): data})
