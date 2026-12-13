@echo off
setlocal
cd /d "%~dp0..\.." || exit /b 1
python "%~dp0update_rules.py" --exclusive
set "result=%errorlevel%"
pause
exit /b %result%
