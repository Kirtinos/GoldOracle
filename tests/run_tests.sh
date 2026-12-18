#!/bin/sh
# Runs GoldOracle's tests. Needs gcc and the Lua 5.4 shared library (liblua5.4), plus Python 3.
set -e
cd "$(dirname "$0")"
LIB=$(ls /usr/lib/*/liblua5.4.so* /usr/lib/liblua5.4.so* 2>/dev/null | head -1)
[ -n "$LIB" ] || { echo "liblua5.4 not found (install liblua5.4-0)"; exit 1; }
gcc host.c -o lua-host "$LIB"
GOLDORACLE_DIR=.. ./lua-host addon_test.lua > addon_test.log
echo "addon test: ok ($(wc -l < addon_test.log) log lines, see tests/addon_test.log)"
python3 companion/model_test.py
python3 companion/history_test.py
python3 companion/cloud_test.py
python3 companion/wowhead_test.py
python3 companion/dayprofile_test.py
python3 companion/app_test.py
python3 companion/publish_test.py
python3 companion/wide_test.py
python3 companion/updater_test.py
python3 companion/collect_skip_test.py
echo "companion test: ok"
