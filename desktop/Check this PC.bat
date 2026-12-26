@echo off
rem Tests DAPtimizer's engine with made-up songs in a temporary folder. It doesn't touch your music.
chcp 65001 >nul
"%~dp0engine\python\python.exe" -I -B -u "%~dp0engine\self_test.py"
echo.
pause
