#!/bin/bash
# Baut Zeitwache.app neu, direkt in den Ordner Programme (dort findet die Mac-Suche sie).
# Nur nötig, wenn am Code etwas geändert wurde. Neue Sprüche brauchen keinen Neubau.
set -e
cd "$(dirname "$0")"

APP="/Applications/Zeitwache.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Zeitwache</string>
  <key>CFBundleDisplayName</key><string>Zeitwache</string>
  <key>CFBundleExecutable</key><string>Zeitwache</string>
  <key>CFBundleIdentifier</key><string>de.mesut.zeitwache</string>
  <key>CFBundleIconFile</key><string>Zeitwache</string>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>CFBundleAllowMixedLocalizations</key><true/>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key><string>Zeitwache schaut nach, ob im Browser eine gesperrte Seite offen ist, und zeigt dort stattdessen einen Spruch.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"
cp web/* "$APP/Contents/Resources/web/"
cp symbol/Zeitwache.icns "$APP/Contents/Resources/"

echo "  Baue Zeitwache ..."
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/Zeitwache" src/*.swift \
  -framework Cocoa -framework WebKit -framework Network

codesign --force --sign - --identifier de.mesut.zeitwache "$APP"

echo "  Fertig: $APP"
