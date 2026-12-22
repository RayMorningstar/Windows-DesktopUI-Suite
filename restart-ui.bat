@echo off
setlocal

set "QNOTCH_DIR=%~dp0QNotch"
set "QNOTCH_EXE=%QNOTCH_DIR%\QNotch.exe"
set "MUELLE_DIR=%LOCALAPPDATA%\Programs\Muelle"
set "MUELLE_EXE=%MUELLE_DIR%\muelle.exe"
set "OFFSET_PS1=%~dp0offset-qnotch.ps1"

REM Force-close QNotch.exe and muelle.exe if running (silently no-op if not running)
taskkill /F /IM QNotch.exe >nul 2>&1
taskkill /F /IM muelle.exe >nul 2>&1

REM Wait 1 second
ping -n 2 127.0.0.1 >nul

REM Relaunch both cleanly
if exist "%QNOTCH_EXE%" (
    start "" /D "%QNOTCH_DIR%" "%QNOTCH_EXE%" <nul >nul 2>&1
) else (
    echo QNotch.exe not found at "%QNOTCH_EXE%" >&2
)

if exist "%MUELLE_EXE%" (
    start "" /D "%MUELLE_DIR%" "%MUELLE_EXE%" <nul >nul 2>&1
) else (
    echo muelle.exe not found at "%MUELLE_EXE%" >&2
)

if exist "%OFFSET_PS1%" (
    start "" /MIN powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "%OFFSET_PS1%" <nul >nul 2>&1
) else (
    echo offset-qnotch.ps1 not found at "%OFFSET_PS1%" >&2
)

endlocal
exit /b 0
