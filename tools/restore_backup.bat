@echo off
REM Restores a backup of GoldOracle's saved data. Close World of Warcraft first!
cd /d "%~dp0"
python restore_backup.py
pause
