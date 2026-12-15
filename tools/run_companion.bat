@echo off
REM GoldOracle companion: fetches Blizzard hotfix news and auction data every hour.
REM Leave this window open (minimised is fine) while you play.
cd /d "%~dp0"
:loop
python fetch_news.py
python history_import.py
python fetch_auctions.py
echo Next update in 60 minutes. Close this window to stop.
timeout /t 3600 /nobreak >nul
goto loop
