@echo off
REM GoldOracle: download about a month of past auction prices, once.
REM No Battle.net keys needed. Data by Umbral Market - https://umbralmarket.com/forever
cd /d "%~dp0"
python history_import.py %*
pause
