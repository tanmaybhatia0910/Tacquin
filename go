#!/bin/zsh
# Owner-run launcher. Builds, then runs the prototype.
#   ./go            build + live run (10 min safety timeout)
#   ./go dry        build + dry run (shows ring, switches nothing, 60 s)
#   ./go check      build + print pins and permissions
#   ./go fix        emergency: kill tacquin (and a pre-rename Glide.app, Tacquin.app, tacquin-config and Tacquin Config) and restore the pointer/cursor
#   ./go menu FILE  check FILE with Tacquin's own validator, back up the live menu, install FILE (Tacquin reloads it by itself)
#   ./go app        build dist/Tacquin.app, Tacquin Config inside it (scripts/build-app.sh), and open it; Quit Tacquin is in its menu-bar item
#   ./go <flags>    anything else is passed to `tacquin run`
O=$PWD   # where you ran it from: ./go menu takes a path relative to this
cd "${0:A:h}/app" || exit 1
B=.build/release/tacquin
if [[ $1 == fix ]]; then
  pkill -f '\.build/[^ ]*/(tacquin|glide)( |$)'; pkill -x Glide; pkill -x Tacquin; sleep 0.5
  pkill -f '\.build/[^ ]*/tacquin-config( |$)'; pkill -x TacquinConfig     # unsaved edits are lost; menu.json is only ever replaced whole
  [[ -x $B ]] && $B restore
  stty sane; exit 0
fi
if [[ $1 == menu ]]; then
  [[ $2 == /* || $2 == "~"* ]] && F=${~2} || F="$O/$2"; D="$HOME/Library/Application Support/Tacquin"; L="$D/menu.json"
  [[ -n $2 && -f $F && ! -L $F ]] || { echo "usage: ./go menu <menu-file.json>  (a regular file)"; exit 1; }
  [[ -x $B ]] || { swift build -c release >/dev/null 2>&1 || { echo "BUILD FAILED"; exit 1; }; }
  $B check menu "$F" || { echo "NOT INSTALLED: Tacquin's validator rejected the file (see above). Your menu is unchanged."; exit 1; }
  mkdir -p -m 700 "$D" || exit 1
  [[ -f $L ]] && { cp -p "$L" "$D/../Tacquin-menu.backup-$(date +%Y%m%d-%H%M%S).json" || { echo "backup failed: nothing changed"; exit 1; }; }
  ( umask 077; cp "$F" "$D/.menu.json.new" ) && chmod 600 "$D/.menu.json.new" && mv -f "$D/.menu.json.new" "$L" || { echo "INSTALL FAILED: your menu is unchanged"; exit 1; }
  echo "installed: $L (Tacquin reloads it by itself while the ring is closed; the old one is in Application Support/Tacquin-menu.backup-*.json)"
  exit 0
fi
# Never two copies at once: each would install a tap and open its own ring on the same tap.
if [[ $1 == app ]] && pgrep -f '.build/.*/tacquin run' >/dev/null; then echo "tacquin run is running: end it first."; exit 1; fi
if [[ ${1:-live} != (check|app) ]] && pgrep -x 'Tacquin|Glide' >/dev/null; then echo "Tacquin.app (or the old Glide.app) is running: Quit it from its menu-bar item first."; exit 1; fi
if [[ $1 == app ]]; then
  # `open` on a running Tacquin would only bring the old build forward.
  if pgrep -x 'Tacquin|Glide' >/dev/null; then echo "Tacquin (or the old Glide) is already running: Quit it from its menu-bar item, then ./go app again."; exit 1; fi
  ../scripts/build-app.sh || { echo "BUILD FAILED"; exit 1; }
  exec open ../dist/Tacquin.app
fi
out=$(swift build -c release 2>&1) || { print -r -- "$out" | grep -E "error" | head -20; echo "BUILD FAILED"; exit 1; }
echo "build ok"
case ${1:-live} in
  dry)   exec $B run --dry ;;
  check) exec $B check ;;
  live)  exec $B run --safety-seconds 600 ;;
  *)     exec $B run "$@" ;;
esac
