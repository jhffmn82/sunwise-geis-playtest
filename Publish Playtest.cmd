@echo off
setlocal
cd /d "%~dp0"
python -u web\campaign\publish.py %*
set "result=%ERRORLEVEL%"
if not "%result%"=="0" echo Publishing stopped with error %result%.
pause
exit /b %result%
