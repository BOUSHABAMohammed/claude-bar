#!/usr/bin/env bash
# Build "Claude Bar.app" with PyInstaller.
# Packaging as an app gives claude-bar its own macOS privacy identity, so
# Full Disk Access (needed to read browser cookies) is granted to this app
# only, not to every script run by the Python interpreter.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Claude Bar"
BUNDLE_ID="com.boushaba.claude-bar"

rm -rf build dist
uv run --frozen --no-dev --with pyinstaller==6.16.0 pyinstaller \
    --noconfirm --clean --windowed --onedir \
    --name "$APP_NAME" \
    --osx-bundle-identifier "$BUNDLE_ID" \
    --add-data "icons8-claude-ai-96.png:." \
    --collect-all curl_cffi \
    claude_bar.py

PLIST="dist/$APP_NAME.app/Contents/Info.plist"
# Menu bar only: no Dock icon, no app switcher entry
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" "$PLIST"
VERSION=$(sed -nE 's/^VERSION = "([^"]+)".*/\1/p' claude_bar.py)
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
# Plist edits invalidate the signature: re-sign ad hoc
codesign --force --deep --sign - "dist/$APP_NAME.app"

echo "Built dist/$APP_NAME.app"
