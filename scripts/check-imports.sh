#!/bin/bash
# docs/19 §2 and §5 C4: the clipboard boundary, checked on imports. Read-only; exits non-zero on any violation.
#   ClipCore     Foundation only (pure).
#   ClipCapture  AppKit, Foundation and ClipCore only: it cannot name the gate, the event tap or the pointer freeze.
#   Platform, InputCore, TapCore, ShellCore and HUD import neither (C5: ShellCore and the HUD get ids and cleaned labels
#   as ShellCore's own ClipRow); ClipCapture is imported only by App and the selftest.
# docs/18 §6 (M8), the config app boundary:
#   ConfigCore   Foundation, Darwin and ShellCore only; TacquinConfig AppKit, Foundation, ConfigCore and ShellCore only (never
#   Platform, App, HUD, InputCore). ConfigCore is imported only by TacquinConfig and the selftest (Tacquin never writes menu.json).
#   Neither names an event tap, Accessibility, IPC, the network, a process launch, the pasteboard or NSWorkspace (it runs
#   no action), checked on the source text.
# Every target but the selftest (README, SECURITY.md, docs/19 §6: "no network code"), and TapCore, which the app links:
#   no networking import and no networking name in the source text. Opening a link stays NSWorkspace's (the browser's network).
# Every import form counts: @testable, @_exported, @_spi(...), `import struct M.X`, and imports inside #if.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/app/Sources"
fail=0

# `import A; import B` on one line would hide B from the checks below: refuse that form anywhere (verifier, C3/C4).
if grep -rnE --include='*.swift' ';[[:space:]]*import[[:space:]]' "$SRC" >/dev/null; then
  grep -rnE --include='*.swift' ';[[:space:]]*import[[:space:]]' "$SRC" | sed 's/^/check-imports: FAIL one-line multiple imports: /'
  fail=1
fi

# The module names imported by the .swift files under $1, one per line.
imports() {
  grep -rhE --include='*.swift' '^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*import[[:space:]]' "$1" \
    | sed -E 's/^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*).*/\5/' \
    | sort -u
}

# only <dir> <module...>: the target may import these and nothing else.
only() {
  local dir=$1; shift
  [[ -d $dir ]] || { echo "check-imports: FAIL ${dir#"$ROOT"/} is missing"; fail=1; return; }
  local m
  for m in $(imports "$dir"); do
    [[ " $* " == *" $m "* ]] || { echo "check-imports: FAIL ${dir#"$ROOT"/} imports $m (allowed: $*)"; fail=1; }
  done
}

# never <dir> <module...>: the target must not import any of these.
never() {
  local dir=$1; shift
  [[ -d $dir ]] || { echo "check-imports: FAIL ${dir#"$ROOT"/} is missing"; fail=1; return; }
  local m
  for m in $(imports "$dir"); do
    [[ " $* " == *" $m "* ]] && { echo "check-imports: FAIL ${dir#"$ROOT"/} imports $m"; fail=1; }
  done
  return 0
}

only "$SRC/ClipCore" Foundation
only "$SRC/ClipCapture" AppKit Foundation ClipCore
for d in "$SRC/Platform" "$SRC/InputCore" "$SRC/ShellCore" "$SRC/HUD" "$ROOT/m0/Sources/TapCore"; do never "$d" ClipCore ClipCapture; done
for d in "$SRC"/*/; do
  case "$(basename "$d")" in App|selftest|ClipCapture) ;; *) never "${d%/}" ClipCapture ;; esac
done

only "$SRC/ConfigCore" Foundation Darwin ShellCore
only "$SRC/TacquinConfig" AppKit Foundation ConfigCore ShellCore
for d in "$SRC"/*/; do
  case "$(basename "$d")" in TacquinConfig|selftest|ConfigCore) ;; *) never "${d%/}" ConfigCore ;; esac
done
forbidden='CGEvent|tapCreate|AXUIElement|AXIsProcessTrusted|IOHID|NSWorkspace|NSPasteboard|URLSession|NWConnection|NSXPC|xpc_|CFMessagePort|DistributedNotificationCenter|NSAppleScript|Process\(|posix_spawn|dlopen|system\('
for d in "$SRC/ConfigCore" "$SRC/TacquinConfig"; do
  if [[ -d $d ]] && grep -rnE --include='*.swift' "$forbidden" "$d" >/dev/null; then
    grep -rnE --include='*.swift' "$forbidden" "$d" | sed 's/^/check-imports: FAIL the config app names a forbidden API: /'
    fail=1
  fi
done

network='URLSession|URLRequest|NSURLConnection|NSURLSession|CFNetwork|CFSocket|CFStreamCreatePair|CFHTTP|NW(Connection|Listener|Browser|Endpoint|PathMonitor)|nw_[a-z]+_|WKWebView|(^|[^A-Za-z0-9_])(socket|getaddrinfo|gethostbyname|connect|sendto|recvfrom)[[:space:]]*\('
for d in "$SRC"/*/ "$ROOT/m0/Sources/TapCore"; do
  d=${d%/}
  [[ $(basename "$d") == selftest ]] && continue   # never shipped
  never "$d" Network NetworkExtension CFNetwork FoundationNetworking WebKit MultipeerConnectivity
  if grep -rnE --include='*.swift' "$network" "$d" >/dev/null; then
    grep -rnE --include='*.swift' "$network" "$d" | sed 's/^/check-imports: FAIL a networking name: /'
    fail=1
  fi
done

if [[ $fail -ne 0 ]]; then echo "check-imports: a boundary is broken (docs/19 §2 clipboard, docs/18 §6 config app, no network code)"; exit 1; fi
echo "check-imports: ok (ClipCore: Foundation only; ClipCapture: AppKit, Foundation, ClipCore; neither in Platform, InputCore, TapCore, ShellCore, HUD; ConfigCore: Foundation, Darwin, ShellCore; TacquinConfig: AppKit, Foundation, ConfigCore, ShellCore; ConfigCore only in TacquinConfig and selftest; no tap, Accessibility, IPC, network, launch or pasteboard names in either; no networking import or name in any target but the selftest)"
