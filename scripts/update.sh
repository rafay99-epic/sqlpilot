#!/bin/bash
# update.sh <app pid> <SQLPilot.app> <version> <DMG url> [brew]. SQLPILOT_RELAUNCH=0 skips reopening (tests).
set -uo pipefail
pid=$1 app=$2 version=$3 url=$4 brew=${5:-}
TEAM=MGH5K382YN
CASK=rafay99-epic/apps/sqlpilot
LOG_DIR="$HOME/Library/Logs/SQLPilot"

log() { mkdir -p "$LOG_DIR" && printf '%s [update] %s\n' "$(date '+%H:%M:%S')" "$*" >>"$LOG_DIR/$(date +%F).log"; }
logged() { "$@" 2>&1 | while IFS= read -r line; do log "  $line"; done; return "${PIPESTATUS[0]}"; }
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null; }
at_least() { awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, "."); for (i = 1; i <= (n > m ? n : m); i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 > y[i] + 0); exit 0 }'; }
installed() { local v; v=$(version_of "$app") && [ -n "$v" ] && at_least "$v" "$version"; }
signed_by_us() { codesign --verify --deep --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$1" 2>/dev/null; }

case $app in */SQLPilot.app) ;; *) log "ERROR: $app isn't SQLPilot.app"; exit 1 ;; esac

for _ in $(seq 120); do
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.5
done
if kill -0 "$pid" 2>/dev/null; then log "ERROR: SQLPilot didn't quit, update skipped"; exit 1; fi
log "updating $app to $version"

if [ -n "$brew" ]; then
  log "brew upgrade --cask $CASK"
  if ! { logged "$brew" update --quiet && logged env HOMEBREW_NO_AUTO_UPDATE=1 "$brew" upgrade --cask "$CASK"; }; then
    log "Homebrew didn't finish, trying the DMG"
  fi
fi

if ! installed; then
  work=$(mktemp -d)
  rm -rf "$app.new"
  if logged curl -fsSL --retry 3 --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$work/SQLPilot.dmg" "$url" \
    && logged hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$work/mnt" "$work/SQLPilot.dmg"; then
    # The copy is what gets verified and installed.
    if [ "$(version_of "$work/mnt/SQLPilot.app")" != "$version" ]; then
      log "ERROR: the download isn't SQLPilot $version"
    elif ! ditto "$work/mnt/SQLPilot.app" "$app.new" 2>/dev/null; then
      log "ERROR: couldn't copy the update next to $app"
    elif ! signed_by_us "$app.new"; then
      log "ERROR: the download isn't signed by SQLPilot's developer, not installing it"
    elif rm -rf "$app.old" && mv "$app" "$app.old"; then
      if mv "$app.new" "$app"; then rm -rf "$app.old"; else mv "$app.old" "$app"; fi
    else
      log "ERROR: couldn't move the old $app aside"
    fi
    rm -rf "$app.new"
    hdiutil detach -quiet -force "$work/mnt" || true
  else
    log "ERROR: couldn't download or open $url"
  fi
  rm -rf "$work"
fi

if installed; then log "updated to $(version_of "$app")"; else log "ERROR: update to $version failed, still on $(version_of "$app")"; fi
[ "${SQLPILOT_RELAUNCH:-1}" = 0 ] || open "$app"
