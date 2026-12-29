#!/bin/bash
# Draws the README's pictures into site/pictures, offscreen: no window, nothing opened (design/readme/make-pictures.swift).
# After `cd app && swift build -c release`.
set -euo pipefail
cd "$(dirname "$0")/.."; R=app/.build/release; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
swiftc -swift-version 6 -parse-as-library -module-cache-path app/.build/preview-module-cache -I $R app/Sources/HUD/*.swift design/readme/make-pictures.swift $R/ShellCore.o $R/TapCore.o -o "$T/draw"
mkdir "$T/config"; $R/tacquin-config --selftest --render "$T/config" >/dev/null 2>&1
$R/tacquin check first-run --render "$T/setup" >/dev/null 2>&1
mkdir -p site/pictures; "$T/draw" site/pictures "$T/config" "$T/setup"
