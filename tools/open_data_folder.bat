@echo off
REM Opens the folder with your GoldOracle settings, history and backups.
if not exist "%LOCALAPPDATA%\GoldOracle" mkdir "%LOCALAPPDATA%\GoldOracle"
explorer "%LOCALAPPDATA%\GoldOracle"
