#!/bin/bash
# Smartcast updater for Mac.
# Copies the code from the newest smartcast_app*.zip in your Downloads folder
# into this folder. The first time, it also creates the iPhone/Android/web
# folders. Every time, it generates the app icon, sets the name "Smartcast"
# and makes sure iPhone's Bluetooth permission text is present.
#
# Keep this file in your project folder and run it from Terminal:
#   bash update_mac.command

cd "$(dirname "$0")" || exit 1

zip=$(ls -t "$HOME"/Downloads/smartcast_app*.zip 2>/dev/null | head -n 1)
if [ -z "$zip" ]; then
  echo "No smartcast_app*.zip found in your Downloads folder."
  exit 1
fi
echo "Updating from $(basename "$zip")"

tmp=$(mktemp -d)
unzip -q "$zip" -d "$tmp"
lib=$(find "$tmp" -maxdepth 3 -type d -name lib | head -n 1)
if [ -z "$lib" ]; then
  echo "That zip has no lib folder."
  rm -rf "$tmp"
  exit 1
fi
src=$(dirname "$lib")

# Keep your own settings (e.g. useMockCast) instead of overwriting them
saved=""
if [ -f lib/config.dart ]; then
  saved=$(mktemp)
  cp lib/config.dart "$saved"
fi

mkdir -p lib test
cp -R "$src/lib/." lib/
[ -d "$src/test" ] && cp -R "$src/test/." test/
if [ -d "$src/assets" ]; then mkdir -p assets && cp -R "$src/assets/." assets/; fi
for f in pubspec.yaml README.md; do
  [ -f "$src/$f" ] && cp "$src/$f" .
done

if [ -n "$saved" ]; then
  cp "$saved" lib/config.dart
  rm -f "$saved"
  echo "Kept your existing lib/config.dart settings."
fi
rm -rf "$tmp"

# First time only: create the iOS, Android and web project folders
if [ ! -d ios ]; then
  echo "First-time setup: adding the iPhone, Android and web folders..."
  org="com.$(whoami | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
  flutter create --project-name smartcast --org "$org" --platforms=ios,android,web . || exit 1
fi
rm -f test/widget_test.dart   # Flutter's sample test doesn't match this app

echo "Getting packages..."
flutter pub get || exit 1

echo "Generating app icons..."
dart run flutter_launcher_icons || echo "Icon generation failed (see above). The app still works with the old icon."

# iPhone: name under the icon + Bluetooth permission text
plist=ios/Runner/Info.plist
if [ -f "$plist" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Smartcast" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string Smartcast" "$plist"
  /usr/libexec/PlistBuddy -c "Print :NSBluetoothAlwaysUsageDescription" "$plist" >/dev/null 2>&1 \
    || /usr/libexec/PlistBuddy -c "Add :NSBluetoothAlwaysUsageDescription string 'Smartcast uses Bluetooth to connect to your cast and control its temperature.'" "$plist"
fi

# Android: name under the icon
manifest=android/app/src/main/AndroidManifest.xml
[ -f "$manifest" ] && perl -0pi -e 's/android:label="[^"]*"/android:label="Smartcast"/' "$manifest"

echo
echo "Done."
echo "  Run on your iPhone:  flutter run --release"
echo "  Run in Chrome:       flutter run -d chrome"
