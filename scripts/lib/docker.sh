# shellcheck shell=bash
# Docker Desktop settings (VM size, first-run screens) and restarts.
# Sourced by setup.sh; defines functions only.

# Writes Docker Desktop's VM size and skips its first-run screens. Docker
# Desktop must not be running, or it overwrites the file on quit.
write_docker_settings() { # <vm MB> <cpus>
  mkdir -p "$(dirname "$DOCKER_SETTINGS")"
  [ -s "$DOCKER_SETTINGS" ] || echo '{}' >"$DOCKER_SETTINGS"
  plutil -replace MemoryMiB -integer "$1" "$DOCKER_SETTINGS"
  plutil -replace Cpus -integer "$2" "$DOCKER_SETTINGS"
  plutil -replace SwapMiB -integer 1024 "$DOCKER_SETTINGS"
  # Pauses the VM after idle time with no containers running.
  plutil -replace UseResourceSaver -bool true "$DOCKER_SETTINGS"
  plutil -replace DisplayedOnboarding -bool true "$DOCKER_SETTINGS"
  plutil -replace ShowInstallScreen -bool false "$DOCKER_SETTINGS"
}

# Quits Docker Desktop and waits until it's gone (about 12 s). Fails on versions
# before 4.37, which lack the command. AppleScript's "quit" is no substitute: it
# can leave Docker half-stopped, hanging every docker command.
quit_docker_desktop() {
  local rc=0
  bounded 45 docker desktop stop >/dev/null 2>&1 || rc=$?
  # Force only a quit that hangs: a forced stop can damage container logs.
  if ((rc == 124)); then rc=0; bounded 20 docker desktop stop --force >/dev/null 2>&1 || rc=$?; fi
  return "$rc"
}

restart_docker_desktop_with() { # <vm MB> <cpus>
  quit_docker_desktop || osascript -e 'quit app "Docker"' >/dev/null 2>&1 || true
  wait_for 60 docker_down || die "Docker Desktop did not quit. Quit it from the menu bar and run this again."
  sleep 3
  write_docker_settings "$1" "$2"
  open -ga Docker
  wait_for 180 docker_up || die "Docker Desktop did not come back. Open it and run this again."
}
