@echo off
setlocal enabledelayedexpansion

REM Expedition Horizon: Open-World Driving, Exploration & Survival Sandbox
REM Windows launcher (requires Godot 4.7 Standard)

set "DIR=%~dp0"
if "%DIR:~-1%"=="\" set "DIR=%DIR:~0,-1%"

set "GODOT="

if defined GODOT_BIN (
    if exist "%GODOT_BIN%" set "GODOT=%GODOT_BIN%"
)

if not defined GODOT (
    if exist "%DIR%\godot.exe" set "GODOT=%DIR%\godot.exe"
)

if not defined GODOT (
    for %%F in ("%DIR%\Godot_v4*.exe") do (
        if not defined GODOT set "GODOT=%%~fF"
    )
)

if not defined GODOT (
    for %%C in (godot4.exe godot.exe godot4 godot) do (
        where %%C >nul 2>nul
        if !errorlevel! equ 0 (
            if not defined GODOT (
                for /f "delims=" %%P in ('where %%C') do (
                    if not defined GODOT set "GODOT=%%P"
                )
            )
        )
    )
)

if not defined GODOT (
    for %%P in (
        "%LOCALAPPDATA%\Programs\Godot\Godot.exe"
        "%ProgramFiles%\Godot\Godot.exe"
        "%USERPROFILE%\scoop\shims\godot.exe"
    ) do (
        if exist %%P (
            if not defined GODOT set "GODOT=%%~P"
        )
    )
)

if not defined GODOT (
    echo Error: Godot 4.7 executable not found.
    echo.
    echo Please install Godot Engine 4.7 ^(Standard / GDScript edition^):
    echo   - Download: https://godotengine.org/download/windows/
    echo   - Or via winget: winget install GodotEngine.GodotEngine
    echo   - Or place godot.exe in this folder or set GODOT_BIN=C:\path\to\godot.exe
    pause
    exit /b 1
)

echo ==========================================================
echo  Expedition Horizon ^(Sandbox Stage^)
echo  Using Godot: "%GODOT%"
echo ==========================================================

if not exist "%DIR%\.godot\imported" (
    echo First-time setup: importing 3D models, audio, and shaders into .godot\...
    "%GODOT%" --headless --path "%DIR%" --import
    if errorlevel 1 (
        echo Asset import failed.
        pause
        exit /b 1
    )
)

"%GODOT%" --path "%DIR%" --rendering-method forward_plus %*
endlocal
