@echo off
setlocal
cd /d "%~dp0" || exit /b 1
if not exist ".venv\Scripts\python.exe" (
    echo Run the Windows setup commands in README.md first.
    pause
    exit /b 1
)
".venv\Scripts\python.exe" launcher_py.py
if errorlevel 1 (
    echo EchoNote could not start. Check the dependencies listed in README.md.
    pause
    exit /b 1
)
