@echo off
REM Checks GitHub for a newer GoldOracle and installs it.
cd /d "%~dp0"
python update_addon.py
pause
