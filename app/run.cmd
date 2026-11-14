@echo off
rem Smartcast: runs the app in Chrome.
rem Keep this file in your project folder, next to pubspec.yaml, and double-click it.
rem While it runs:  R = restart with new code,  q = quit.

cd /d "%~dp0"

if not exist "pubspec.yaml" goto :wrongfolder
if exist "web" goto :run

echo Adding the android, ios and web folders - first time only...
call flutter create --project-name smartcast --org com.example --platforms=android,ios,web .
if exist "test\widget_test.dart" del "test\widget_test.dart"

:run
echo Starting the app in Chrome...
call flutter run -d chrome
goto :end

:wrongfolder
echo run.cmd must be in your project folder, next to pubspec.yaml.

:end
echo.
pause
