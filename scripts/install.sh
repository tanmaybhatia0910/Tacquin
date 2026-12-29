#!/bin/bash
# Installs Tacquin @VERSION@: downloads it from @REPO@, checks it, puts it in Applications and opens it.
# Uses no password and changes nothing else. scripts/release.sh fills in the @...@ and puts this next to the download.
set -euo pipefail

VERSION="@VERSION@"
URL="@BASE@/Tacquin-@VERSION@.zip"
SHA256="@SHA256@"
REQUIREMENT='@REQUIREMENT@'

say() { printf '%s\n' "$*"; }
stop() { printf '\nTacquin was not installed: %s\n' "$*" >&2; exit 1; }

main() {      # all in one function: a download cut short runs nothing
  [[ "$(uname -s)" == Darwin ]] || stop "it is an app for the Mac."
  [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" == 1 ]] || stop "it needs a Mac with Apple silicon (M1 or newer)."
  local os; os="$(sw_vers -productVersion)"
  (( ${os%%.*} >= 26 )) || stop "it needs macOS 26 or newer; this Mac has $os."
  ! pgrep -x 'Tacquin|TacquinConfig' >/dev/null || stop "it is running. Close Tacquin Config, choose Quit Tacquin in its menu-bar icon, then paste the line again."

  local apps=/Applications
  [[ -w $apps ]] || { apps="$HOME/Applications"; mkdir -p "$apps"; }
  WORK="$(mktemp -d "$apps/.tacquin-install.XXXXXX")"      # on the same disk, so the last step is one rename
  APP="$apps/Tacquin.app"
  # However this ends, the Tacquin that was there is put back unless the new one is in its place.
  trap '[[ -e $APP || ! -e $WORK/old ]] || mv "$WORK/old" "$APP"; [[ ! -e $APP ]] && [[ -e $WORK/old ]] || rm -rf "$WORK"' EXIT
  trap 'exit 1' HUP INT TERM

  say "Downloading Tacquin $VERSION…"
  curl -fL --progress-bar -o "$WORK/t.zip" "$URL" || stop "the download failed. Check the internet connection and try again."
  [[ "$(shasum -a 256 "$WORK/t.zip" | cut -d' ' -f1)" == "$SHA256" ]] || stop "the download is damaged or not the right file."
  ditto -x -k "$WORK/t.zip" "$WORK/new"
  codesign --verify --deep --strict -R="$REQUIREMENT" "$WORK/new/Tacquin.app" 2>/dev/null || stop "its signature is not Tacquin's."

  if [[ -e $APP ]]; then
    mv "$APP" "$WORK/old" || stop "macOS did not let Terminal replace the Tacquin you have. Drag it from $apps to the Trash, then paste the line again."
  fi
  mv "$WORK/new/Tacquin.app" "$APP" || stop "could not write to $apps."

  say ""
  say "Tacquin is in $apps. It opens now and shows you the last steps."
  open "$APP"
}

main
