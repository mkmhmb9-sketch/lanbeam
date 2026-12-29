@echo off
title LanBeam Desktop
cd /d "%~dp0.."
where pythonw >nul 2>nul
if %errorlevel%==0 (
    start "" pythonw lanbeam_app.py %*
) else (
    python lanbeam_app.py %*
)
