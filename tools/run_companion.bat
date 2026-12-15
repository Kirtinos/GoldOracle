@echo off
REM GoldOracle companion: every hour it updates the addon from GitHub (if set up),
REM fetches Blizzard hotfix news and auction data. Leave this window open while you play.
cd /d "%~dp0"
python run_companion.py
pause
