#!/usr/bin/env python3
"""
Put back a backup of GoldOracle's saved data (prices, forecast grades, ledger, farm
sessions). Close World of Warcraft first: WoW overwrites the file when you log out.

  python restore_backup.py            -> lists backups and asks which one
"""
import configparser
import glob
import os
import shutil
import sys
import time

import common


def main():
    cp = configparser.ConfigParser()
    cp.read(common.find_config(), encoding="utf-8")
    addon_dir = cp.get("game", "addon_dir", fallback="").strip()
    wtf = cp.get("game", "wtf_dir", fallback="").strip()
    root = os.path.join(common.DATA_DIR, "backups")
    backups = sorted(glob.glob(os.path.join(root, "*", "GoldOracle-*.lua")))
    if not backups:
        sys.exit(f"No backups found in {root}. They are made each time the companion runs.")
    for i, b in enumerate(backups, 1):
        acct = os.path.basename(os.path.dirname(b))
        print(f"{i:>3}. {acct}  {os.path.basename(b)[11:21]}  ({os.path.getsize(b) // 1024} KB)")
    pick = input("Number to restore (Enter = newest): ").strip()
    src = backups[int(pick) - 1] if pick else backups[-1]
    acct = os.path.basename(os.path.dirname(src))
    target_dir = os.path.join(common.wtf_dir(addon_dir, wtf), "Account", acct, "SavedVariables")
    if not os.path.isdir(target_dir):
        sys.exit(f"Can't find {target_dir}. Check addon_dir or wtf_dir in config.ini.")
    target = os.path.join(target_dir, "GoldOracle.lua")
    if os.path.exists(target):
        keep = target + time.strftime(".before-restore-%Y%m%d-%H%M%S")
        shutil.copy2(target, keep)
        print(f"Your current file was kept as {os.path.basename(keep)}.")
    shutil.copy2(src, target)
    print(f"Restored {os.path.basename(src)}. Start WoW and log in.")


if __name__ == "__main__":
    main()
