#!/bin/bash
# Slice 9 (docs/15 §2 row 9): builds tacquin in release and assembles dist/Tacquin.app. No Xcode: SwiftPM + codesign
# under Command Line Tools. Writes only app/.build (the normal build) and dist/Tacquin.app, with Tacquin Config inside it (the menu
# editor, docs/18 §6: an app of its own, same identity, no grants). Installs nothing, launches nothing, registers nothing;
# `./go app` opens it.
#
# Signing: with the 'Tacquin Dev' identity from scripts/make-cert.sh (run once by the owner) when the login keychain has
# it; otherwise ad-hoc, and then every rebuild is a new app to macOS and the Accessibility and Input Monitoring grants
# are lost (R18).
set -euo pipefail

# The one bundle identifier. Changing it makes Tacquin a different app to macOS: the grants and the login item are
# asked for again, and the old entries stay in System Settings until removed there.
BUNDLE_ID="dev.tacquin.Tacquin"
IDENTITY="Tacquin Dev"
MIN_MACOS="26.0"            # app/Package.swift platforms (TapCore needs macOS 26)
VERSION="1.0.0"
# docs/18 §6: Tacquin Config's own id (it needs no grant). Tacquin looks for it by this id (InputCore/EditorApp):
# change both together.
CONFIG_ID="dev.tacquin.TacquinConfig"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ -f "$ROOT/app/Package.swift" ]] || { echo "build-app: cannot find app/Package.swift under $ROOT"; exit 1; }
APP="$ROOT/dist/Tacquin.app"
CONFIG_APP="$APP/Contents/Helpers/TacquinConfig.app"     # inside Tacquin (owner, 2026-12-29: one app to install)
ICON="$ROOT/design/icon/AppIcon.icns"     # drawn by design/icon/make-icon.swift

"$ROOT/scripts/check-imports.sh"     # docs/19 C4: the clipboard boundary; a violation fails the build
echo "build-app: swift build -c release"
(cd "$ROOT/app" && swift build -c release --product tacquin) >/dev/null
(cd "$ROOT/app" && swift build -c release --product tacquin-config) >/dev/null   # before any rm: a failed build keeps both old bundles
BIN="$ROOT/app/.build/release/tacquin"
[[ -x "$BIN" ]] || { echo "build-app: $BIN missing after the build"; exit 1; }
CONFIG_BIN="$ROOT/app/.build/release/tacquin-config"
[[ -x "$CONFIG_BIN" ]] || { echo "build-app: $CONFIG_BIN missing after the build"; exit 1; }

# A fresh bundle every time: rm then copy gives the binary a new file, so a running Tacquin keeps its old one.
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Tacquin"
mkdir -p "$APP/Contents/Resources" && cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
BUILD="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"
# docs/19 D3 (owner, 2026-11-18): the three Files & Folders purpose strings (Spotlight hides those folders' files from an
# app without the grant; since 2026-12-29 also for the Drop ring, which moves and copies there). Only these three: no Full Disk Access. Info.plist is not in the designated requirement.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>Tacquin</string>
	<key>CFBundleDisplayName</key><string>Tacquin</string>
	<key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
	<key>CFBundleExecutable</key><string>Tacquin</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleShortVersionString</key><string>${VERSION}</string>
	<key>CFBundleVersion</key><string>${BUILD}</string>
	<key>LSMinimumSystemVersion</key><string>${MIN_MACOS}</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSDesktopFolderUsageDescription</key><string>Tacquin lists the documents you used recently, by name, so you can open one from the ring, and puts files here when you drop them on its Drop ring. It never looks at what is in them and never saves or logs their names.</string>
	<key>NSDocumentsFolderUsageDescription</key><string>Tacquin lists the documents you used recently, by name, so you can open one from the ring, and puts files here when you drop them on its Drop ring. It never looks at what is in them and never saves or logs their names.</string>
	<key>NSDownloadsFolderUsageDescription</key><string>Tacquin lists the documents you used recently, by name, so you can open one from the ring, and puts files here when you drop them on its Drop ring. It never looks at what is in them and never saves or logs their names.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

# Tacquin Config (docs/18 §6, D16): a regular app (window, Dock icon), so no LSUIElement; no usage descriptions (it asks
# for no grant). Opened with no argument it edits ~/Library/Application Support/Tacquin/menu.json. Tacquin opens the one
# inside itself (status item, Edit Menu…).
rm -rf "$ROOT/dist/TacquinConfig.app"      # where it was until 2026-12-29
mkdir -p "$CONFIG_APP/Contents/MacOS"
cp "$CONFIG_BIN" "$CONFIG_APP/Contents/MacOS/TacquinConfig"
mkdir -p "$CONFIG_APP/Contents/Resources" && cp "$ICON" "$CONFIG_APP/Contents/Resources/AppIcon.icns"
cat > "$CONFIG_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>Tacquin Config</string>
	<key>CFBundleDisplayName</key><string>Tacquin Config</string>
	<key>CFBundleIdentifier</key><string>${CONFIG_ID}</string>
	<key>CFBundleExecutable</key><string>TacquinConfig</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleShortVersionString</key><string>${VERSION}</string>
	<key>CFBundleVersion</key><string>${BUILD}</string>
	<key>LSMinimumSystemVersion</key><string>${MIN_MACOS}</string>
	<key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$CONFIG_APP/Contents/Info.plist"
# Read-only keychain query: is the identity there? (No -v: a self-signed certificate is listed as untrusted.)
SIGN="-"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  SIGN="$IDENTITY"
  echo "build-app: signing with '$IDENTITY' (stable: the grants survive rebuilds)"
else
  echo "build-app: ======================================================================"
  echo "build-app: WARNING: no '$IDENTITY' code-signing identity in the keychain: signing AD-HOC."
  echo "build-app: Every rebuild is then a new app to macOS: the Accessibility and Input Monitoring"
  echo "build-app: grants will NOT survive it. Run scripts/make-cert.sh once, then build again."
  echo "build-app: ======================================================================"
fi
# The inner app first: the outer signature seals it (docs/18 §6: same identity).
codesign --force --sign "$SIGN" --identifier "$CONFIG_ID" "$CONFIG_APP"
codesign --force --sign "$SIGN" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --deep --strict "$APP"
for a in "$APP" "$CONFIG_APP"; do codesign -dv "$a" 2>&1 | grep -E "^(Identifier|Authority|Signature|TeamIdentifier)=" || true; done
echo "build-app: ok: $APP (Tacquin Config is inside it)"
