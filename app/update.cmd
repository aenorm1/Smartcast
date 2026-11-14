@echo off
rem Smartcast updater: copies the code from the newest smartcast_app*.zip in
rem your Downloads folder into this project, without touching the android,
rem ios or web folders (except to set the app icon and the name "Smartcast").
rem
rem Keep this file in your project folder (next to pubspec.yaml), then either
rem double-click it or type  .\update  in the VS Code terminal.

setlocal
cd /d "%~dp0"
set "PROJECT=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = Get-Content -Raw -LiteralPath '%~f0'; $m = '#PS' + '-START#'; Invoke-Expression $s.Substring($s.IndexOf($m) + $m.Length)"
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%

#PS-START#
$ErrorActionPreference = "Stop"
$project = $env:PROJECT.TrimEnd('\')

if (-not (Test-Path "$project\pubspec.yaml")) {
    Write-Host "update.cmd must be in your project folder (next to pubspec.yaml)." -ForegroundColor Red
    exit 1
}

$zip = Get-ChildItem "$env:USERPROFILE\Downloads\smartcast_app*.zip" -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $zip) {
    Write-Host "No smartcast_app*.zip found in your Downloads folder." -ForegroundColor Red
    exit 1
}
Write-Host "Updating from $($zip.Name) ($($zip.LastWriteTime))"

$tmp = Join-Path $env:TEMP "smartcast_update"
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Expand-Archive -Path $zip.FullName -DestinationPath $tmp

# The zip contains a smartcast_app folder; find wherever its lib folder landed.
$lib = Get-ChildItem $tmp -Recurse -Directory -Filter lib | Select-Object -First 1
if (-not $lib) {
    Write-Host "That zip has no lib folder." -ForegroundColor Red
    exit 1
}
$src = $lib.Parent.FullName

# Keep your own settings (e.g. useMockCast) instead of overwriting them
$config = "$project\lib\config.dart"
$savedConfig = $null
if (Test-Path $config) { $savedConfig = [IO.File]::ReadAllText($config) }

# Code, tests and the icon
New-Item -ItemType Directory -Force "$project\lib", "$project\test" | Out-Null
Copy-Item "$src\lib\*" "$project\lib\" -Recurse -Force
if (Test-Path "$src\test") { Copy-Item "$src\test\*" "$project\test\" -Recurse -Force }
if (Test-Path "$src\assets") { Copy-Item "$src\assets" "$project\" -Recurse -Force }

if ($savedConfig -ne $null) {
    [IO.File]::WriteAllText($config, $savedConfig)
    Write-Host "Kept your existing lib\config.dart settings."
}

# Flutter's default sample test doesn't match this app
Remove-Item "$project\test\widget_test.dart" -ErrorAction SilentlyContinue

# Top-level files (update.cmd itself is left alone while it is running)
foreach ($f in "pubspec.yaml", "README.md", "run.cmd") {
    if (Test-Path "$src\$f") { Copy-Item "$src\$f" "$project\$f" -Force }
}
Remove-Item $tmp -Recurse -Force

Write-Host "Code updated. Getting packages..." -ForegroundColor Green
flutter pub get

# App icon: generate every size iPhone, Android and web need
if ((Test-Path "$project\assets\icon\icon.png") -and
    ((Test-Path "$project\android") -or (Test-Path "$project\ios") -or (Test-Path "$project\web"))) {
    Write-Host "Generating app icons..." -ForegroundColor Green
    dart run flutter_launcher_icons
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Icon generation failed (see above). The app still works with the old icon." -ForegroundColor Yellow
    }
}

# Name shown under the icon: "Smartcast"
function Set-Text($path, $pattern, $replacement) {
    if (-not (Test-Path $path)) { return }
    $old = [IO.File]::ReadAllText($path)
    $new = [regex]::new($pattern).Replace($old, $replacement, 1)
    if ($new -ne $old) { [IO.File]::WriteAllText($path, $new) }   # UTF-8, no BOM
}
Set-Text "$project\android\app\src\main\AndroidManifest.xml" 'android:label="[^"]*"' 'android:label="Smartcast"'
Set-Text "$project\ios\Runner\Info.plist" '(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)' '${1}Smartcast${2}'
Set-Text "$project\web\index.html" '<title>[^<]*</title>' '<title>Smartcast</title>'
Set-Text "$project\web\manifest.json" '"name":\s*"[^"]*"' '"name": "Smartcast"'
Set-Text "$project\web\manifest.json" '"short_name":\s*"[^"]*"' '"short_name": "Smartcast"'

Write-Host "Done. Press R in the run.cmd window if the app is running, or double-click run.cmd to start it." -ForegroundColor Green
Write-Host "(A new icon only shows after the app is reinstalled: stop it and run it again.)" -ForegroundColor Green
exit 0
