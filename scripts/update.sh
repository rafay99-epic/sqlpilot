#!/bin/bash
# Installs a SQLPilot update once the app has quit, then reopens it. The app
# runs a temp copy of this file, since the bundle it ships in gets replaced:
#
#   update.sh <app pid> <path to SQLPilot.app> <version> <DMG url> [brew path]
#
# With a brew path (SQLPilot came from the Homebrew cask) it upgrades the cask.
# Otherwise, or if that didn't land the new version, it downloads the DMG and
# swaps the app in, but only an app of that version signed with SQLPilot's
# Developer ID. Lines go to today's SQLPilot log. SQLPILOT_RELAUNCH=0 skips
# reopening the app (tests).
set -uo pipefail
pid=$1 app=$2 version=$3 url=$4 brew=${5:-}
TEAM=MGH5K382YN
CASK=rafay99-epic/apps/sqlpilot
LOG_DIR="$HOME/Library/Logs/SQLPilot"

log() { mkdir -p "$LOG_DIR" && printf '%s [update] %s\n' "$(date '+%H:%M:%S')" "$*" >>"$LOG_DIR/$(date +%F).log"; }
# Runs a command with its output in the log; returns the command's status.
logged() { "$@" 2>&1 | while IFS= read -r line; do log "  $line"; done; return "${PIPESTATUS[0]}"; }
version_of() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null; }
installed() { [ "$(version_of "$app")" = "$version" ]; }
signed_by_us() { codesign --verify --deep --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$1" 2>/dev/null; }

case $app in */SQLPilot.app) ;; *) log "ERROR: $app isn't SQLPilot.app"; exit 1 ;; esac

# The app quits right after starting this; give it up to a minute.
for _ in $(seq 120); do
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.5
done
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
  if logged curl -fsSL --retry 3 -o "$work/SQLPilot.dmg" "$url" \
    && logged hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$work/mnt" "$work/SQLPilot.dmg"; then
    # Copy next to the app first and check the copy, so what gets installed is
    # exactly what passed, and a failed copy never touches the old app.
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

if installed; then log "updated to $version"; else log "ERROR: update to $version failed, still on $(version_of "$app")"; fi
[ "${SQLPILOT_RELAUNCH:-1}" = 0 ] || open "$app"
