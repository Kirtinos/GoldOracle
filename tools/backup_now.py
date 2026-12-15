"""Copy GoldOracle's saved data (ledger, price history, settings) outside the WoW folder.

Backups go to %LOCALAPPDATA%\\GoldOracle\\backups\\<account>\\GoldOracle-<date>.lua, one per
day (refreshed when it changes), last 14 days kept. restore_backup.bat puts one back.
No Battle.net keys needed. Best run with the game closed, or after you log out, since
WoW only writes the save file when you log out or /reload.
"""
import configparser
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import common  # noqa: E402


def main():
    cp = configparser.ConfigParser()
    cp.read(common.find_config(None), encoding="utf-8")
    addon = cp.get("game", "addon_dir", fallback="").strip()
    if not addon or not os.path.isdir(addon):
        sys.exit("addon_dir in config.ini isn't set or doesn't exist ([game] section).")
    files = list(common.saved_variable_files(addon, cp.get("game", "wtf_dir", fallback="").strip()))
    if not files:
        sys.exit("No GoldOracle save file found. Log in once with the addon enabled, then log out.")
    n = common.backup_saved_variables(addon, cp.get("game", "wtf_dir", fallback="").strip())
    folder = os.path.join(common.ensure_data_dir(), "backups")
    print(f"{n} save file(s) copied to {folder}" if n else f"Backups in {folder} are already up to date.")


if __name__ == "__main__":
    main()
