@echo off
rem Runs the Smartcast firmware test on Windows.
rem Needs g++ from MSYS2 (see README). Finds it automatically in the usual places.
cd /d "%~dp0"

if not exist "firmware_test.cpp" goto wrongplace
if not exist "mock\Arduino.h" goto wrongplace
if not exist "..\smartcast_firmware.ino" goto wrongplace

set "GPP="
set "GPPDIR="
where g++ >nul 2>nul && set "GPP=g++"
if not defined GPP if exist "C:\msys64\ucrt64\bin\g++.exe" set "GPPDIR=C:\msys64\ucrt64\bin"
if not defined GPP if not defined GPPDIR if exist "C:\msys64\mingw64\bin\g++.exe" set "GPPDIR=C:\msys64\mingw64\bin"
if defined GPPDIR set "GPP=%GPPDIR%\g++.exe"

if not defined GPP goto nocompiler

rem The compiler needs the DLLs in its own folder: put that folder first on PATH (for this window only).
if defined GPPDIR set "PATH=%GPPDIR%;%PATH%"

echo Building the test...
"%GPP%" -std=c++17 -static -I mock firmware_test.cpp -o firmware_test.exe
if errorlevel 1 goto end
echo.
firmware_test.exe
goto end

:nocompiler
echo No C++ compiler found. Install it once:
echo   1. Open PowerShell and run:   winget install -e --id MSYS2.MSYS2
echo      (or download the installer from https://www.msys2.org)
echo   2. Open "MSYS2 UCRT64" from the Start menu and run:
echo          pacman -S --needed mingw-w64-ucrt-x86_64-gcc
echo      and press Enter / Y when asked.
echo   3. Double-click run_tests.cmd again.

:wrongplace
echo run_tests.cmd is not in the right folder.
echo This window is running from:  %~dp0
echo.
echo It must be inside  smartcast_firmware\test_on_computer\  next to firmware_test.cpp
echo and the mock folder. If you opened the zip, extract it first:
echo   right-click smartcast_firmware.zip ^> Extract All, then open the extracted folder.
goto end

:end
echo.
pause
