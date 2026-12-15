@echo off
REM Copy GoldOracle's saved data (ledger, history, settings) outside the WoW folder.
cd /d "%~dp0"
python backup_now.py
pause
