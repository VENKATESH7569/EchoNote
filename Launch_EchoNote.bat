@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

set "RELEASE_EXE=%~dp0build\windows\x64\runner\Release\echonote.exe"

:: 1. If already built, launch immediately
if exist "%RELEASE_EXE%" (
    start "" "%RELEASE_EXE%"
    exit /b 0
)

:: 2. Configure portable Flutter & Git paths if present
if exist "D:\dev\flutter\bin\flutter.bat" (
    set "PATH=D:\dev\flutter\bin;D:\dev\git\cmd;%PATH%"
)

where flutter >nul 2>nul
if errorlevel 1 (
    echo [EchoNote] Flutter SDK was not found in PATH or D:\dev\flutter\bin.
    echo Please install Flutter or copy a prebuilt EchoNote Release folder.
    pause
    exit /b 1
)

:: 3. Check for Visual Studio C++ Desktop workload
set "HAS_VCTOOLS="
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if exist "%VSWHERE%" (
    for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do (
        set "HAS_VCTOOLS=%%i"
    )
)

if "%HAS_VCTOOLS%"=="" (
    echo ============================================================================
    echo  EchoNote needs a one-time setup: Visual Studio 2022 C++ Build Tools
    echo  ^(Desktop development with C++^) to compile echonote.exe on Windows.
    echo ============================================================================
    echo.
    set /p "INSTALL_CHOICE=Install Visual Studio 2022 C++ Build Tools now via winget? [Y/N]: "
    if /i "!INSTALL_CHOICE!"=="Y" (
        echo Starting Visual Studio Build Tools installer ^(accept the UAC prompt^)...
        powershell -NoProfile -Command "Start-Process winget -ArgumentList 'install --id Microsoft.VisualStudio.2022.BuildTools --source winget --override \"--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended\"' -Verb RunAs -Wait"
        echo.
        echo Also opening Windows Developer Settings ^(turn Developer Mode ON if off^)...
        start ms-settings:developers
        echo Please re-run Launch_EchoNote.bat after installation finishes.
    ) else (
        echo Cancelled. Install Visual Studio C++ Build Tools and re-run this file.
    )
    pause
    exit /b 1
)

echo [EchoNote] Building Windows desktop app ^(first launch only^)...
call flutter pub get
if errorlevel 1 (
    echo [EchoNote] flutter pub get failed.
    pause
    exit /b 1
)

call flutter build windows --release
if errorlevel 1 (
    echo.
    echo [EchoNote] Build failed. Make sure Windows Developer Mode is ON ^(ms-settings:developers^).
    pause
    exit /b 1
)

if exist "%RELEASE_EXE%" (
    start "" "%RELEASE_EXE%"
    exit /b 0
)

echo [EchoNote] Expected executable not found at %RELEASE_EXE%
pause
exit /b 1
