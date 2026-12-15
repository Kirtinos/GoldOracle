#!/usr/bin/env python3
"""
GoldOracle companion loop. Every hour:
  1. update the addon from GitHub (if a token is set up)
  2. fetch Blizzard hotfix news
  3. fetch auction data and forecasts

Each step runs as its own process, so right after an update the newest code is used.
Started by run_companion.bat; close the window to stop.
"""
import hashlib
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
INTERVAL_MIN = 60


def run(script, *args):
    return subprocess.run([sys.executable, os.path.join(HERE, script), *args], cwd=HERE).returncode


def own_hash():
    with open(os.path.abspath(__file__), "rb") as f:
        return hashlib.sha1(f.read()).hexdigest()


def main():
    started_as = own_hash()
    while True:
        print(time.strftime("[%H:%M] ") + "Checking for a GoldOracle update...")
        run("update_addon.py")            # an update problem never stops the data fetching
        if own_hash() != started_as:
            print("  The companion itself was updated: close this window and start run_companion.bat again when convenient.")
            started_as = own_hash()
        run("fetch_news.py")
        run("fetch_auctions.py")
        print(f"Next update in {INTERVAL_MIN} minutes. Close this window to stop.\n")
        time.sleep(INTERVAL_MIN * 60)


if __name__ == "__main__":
    main()
