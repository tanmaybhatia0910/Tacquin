#!/bin/bash
# Makes the downloads in dist/release: Tacquin-<version>.dmg (drag to Applications), Tacquin-<version>.zip and install.sh (the one line for
# Terminal) and their SHA-256. Builds, signs and checks; publishes nothing. Attach all four to the GitHub release v<version>: install.sh
# fetches the zip from there. Self-signed, not notarized (README, Install). Refuses to pack an ad-hoc build: users would lose their
# permissions at every update. Mounts the new disk image for a moment, without a window.
set -euo pipefail
REPO="tanmaybhatia0910/Tacquin"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"
"$ROOT/app/.build/release/tacquin" check first-run >/dev/null || { echo "release: Tacquin would not start: run app/.build/release/tacquin check first-run"; exit 1; }
APP="$ROOT/dist/Tacquin.app"; OUT="$ROOT/dist/release"; GUIDE="If macOS blocks Tacquin.png"
for a in "$APP" "$APP/Contents/Helpers/TacquinConfig.app"; do
  bin="$a/Contents/MacOS/$(basename "$a" .app)"
  codesign --verify --deep --strict "$a"
  codesign -d -r- "$a" 2>&1 | grep -q 'certificate' || { echo "release: $a is signed ad-hoc; run scripts/make-cert.sh once, on the machine that makes releases"; exit 1; }
  if otool -L "$bin" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)'; then echo "release: $a needs a library that macOS does not have"; exit 1; fi
  leak="$(strings -a "$bin" | grep -E '/Users/[A-Za-z]|/private/tmp/' | grep -v '/Users/Shared' || true)"
  if [[ -n $leak ]]; then echo "release: $a contains a path from this machine:"; echo "$leak" | head -5; exit 1; fi
done
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
REQUIREMENT="$(codesign -d -r- "$APP" 2>/dev/null | sed -n 's/^designated => //p')"
[[ $REQUIREMENT == 'identifier "dev.tacquin.Tacquin" and certificate leaf = H"'* ]] || { echo "release: cannot read the app's signature: $REQUIREMENT"; exit 1; }
STAGE="$(mktemp -d)"; VOL=""
trap '[[ -z $VOL ]] || hdiutil detach -quiet "$VOL" || true; rm -rf "$STAGE"' EXIT
rm -rf "$OUT"; mkdir -p "$OUT"

ZIP="$OUT/Tacquin-$VERSION.zip"
ditto -c -k --keepParent --norsrc --noextattr "$APP" "$ZIP"
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
sed -e "s|@VERSION@|$VERSION|g; s|@REPO@|github.com/$REPO|g; s|@BASE@|https://github.com/$REPO/releases/download/v$VERSION|g; s|@SHA256@|$SHA|g" \
    -e "s|@REQUIREMENT@|$REQUIREMENT|g" "$ROOT/scripts/install.sh" > "$OUT/install.sh"
if grep -n '@[A-Z0-9]*@' "$OUT/install.sh"; then echo "release: install.sh is not filled in"; exit 1; fi
bash -n "$OUT/install.sh"

[[ ! -e /Volumes/Tacquin ]] || { echo "release: eject the disk image Tacquin first"; exit 1; }
swift "$ROOT/design/dmg/make-art.swift" "$ROOT/design/icon/AppIcon.icns" "$STAGE"
mkdir -p "$STAGE/dmg/.background"
tiffutil -cathidpicheck "$STAGE/background.png" "$STAGE/background@2x.png" -out "$STAGE/dmg/.background/background.tiff" 2>/dev/null
cp "$STAGE/guide.png" "$STAGE/dmg/$GUIDE"
ditto --norsrc --noextattr "$APP" "$STAGE/dmg/Tacquin.app"
ln -s /Applications "$STAGE/dmg/Applications"
hdiutil create -quiet -volname Tacquin -fs HFS+ -format UDRW -size 60m -srcfolder "$STAGE/dmg" "$STAGE/rw.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -readwrite "$STAGE/rw.dmg"; VOL=/Volumes/Tacquin
python3 -I "$ROOT/scripts/make-dmg.py" "$VOL" "$GUIDE"
codesign --verify --deep --strict "$VOL/Tacquin.app"
rm -rf "$VOL/.fseventsd" "$VOL/.Trashes"; sync
hdiutil detach -quiet "$VOL"; VOL=""
hdiutil convert -quiet "$STAGE/rw.dmg" -format UDZO -o "$OUT/Tacquin-$VERSION.dmg"
(cd "$OUT" && shasum -a 256 *.dmg *.zip install.sh > SHA256.txt)
echo "release: ok: $OUT"; cat "$OUT/SHA256.txt"
