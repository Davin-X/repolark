#!/bin/sh
# Builds Repolark.app into .build/app/.
# shortcut: ad-hoc signed; use a Developer ID and notarization before release.
set -eu
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
swift build -c release --product Repolark
BIN="$(swift build -c release --show-bin-path)/Repolark"

APP=".build/app/Repolark.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp assets/AppIcon.icns "$APP/Contents/Resources/"
cp "$BIN" "$APP/Contents/MacOS/Repolark"

# The bundle identifier is a placeholder (docs/decisions.md): settle it before any release.
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>app.repolark.dev</string>
    <key>CFBundleName</key><string>Repolark</string>
    <key>CFBundleExecutable</key><string>Repolark</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --sign - "$APP"
codesign --verify "$APP"
echo "Built $APP"
