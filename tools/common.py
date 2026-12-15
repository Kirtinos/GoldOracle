"""
Shared paths for the GoldOracle companion.

Everything the companion keeps lives OUTSIDE the addon folder, so updating or
reinstalling the addon never touches it:

  %LOCALAPPDATA%\\GoldOracle\\config.ini       your settings and API secret
  %LOCALAPPDATA%\\GoldOracle\\market.sqlite    auction history (weeks of it)
  %LOCALAPPDATA%\\GoldOracle\\news.json        hotfix posts already fetched
  %LOCALAPPDATA%\\GoldOracle\\backups\\        daily copies of the addon's saved data

The addon's own saved data (forecast grades, ledger, farm sessions, prices) is kept by
WoW in WTF\\Account\\<account>\\SavedVariables\\GoldOracle.lua, which an addon update
doesn't touch either. The backups here are extra protection in case that file is
lost or damaged.
"""
import glob
import os
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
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
