@echo off
REM Checks your Battle.net API client and lists the Forever auction houses.
cd /d "%~dp0"
python fetch_auctions.py --discover
pause
