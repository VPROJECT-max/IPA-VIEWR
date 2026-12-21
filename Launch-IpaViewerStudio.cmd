@echo off
setlocal
set "STUDIO_DIR=%~dp0IpaViewerStudio"
set "STUDIO_EXE=%STUDIO_DIR%\bin\Release\IpaViewerStudio.exe"
if not exist "%STUDIO_EXE%" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%STUDIO_DIR%\build.ps1"
)
start "" "%STUDIO_EXE%" %*
