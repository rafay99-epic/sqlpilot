# shellcheck shell=bash
# Small helpers: Docker checks, waiting, downloads, admin prompts.
# Sourced by setup.sh; defines functions only.

# Runs a command, but gives up after <seconds>: exit 124, like timeout(1),
# which macOS lacks. A stuck Docker Desktop hangs docker commands forever.
bounded() { # bounded <seconds> <command...>
  local secs=$1 pid watch rc=0; shift
  "$@" &
  pid=$!
  # Its own output goes nowhere, so it can't hold the app's pipe open.
  (sleep "$secs" && kill "$pid") >/dev/null 2>&1 &
  watch=$!
  wait "$pid" 2>/dev/null || rc=$?  # no "Terminated" notice
  { kill "$watch" && wait "$watch"; } 2>/dev/null || true
  # 143 is SIGTERM from the watcher, even if it hadn't exited yet.
  if ((rc == 143)); then return 124; fi
  return "$rc"
}

# 0 when Docker answers; 124 when it's running but stuck, else not running.
docker_up() { bounded 20 command docker info >/dev/null 2>&1; }
docker_down() { ! docker_up; }

wait_for() { # wait_for <seconds> <command...>: retries twice a second until it succeeds
  local end=$((SECONDS + $1)); shift
  until "$@"; do
    ((SECONDS < end)) || return 1
    sleep 0.5
  done
}

download() { # download <url> <file> <label>
  say "Downloading $3..."
  curl -fL --retry 3 $([ -n "$UI" ] && echo -sS || echo --progress-bar) -o "$2" "$1" || die "Downloading $3 failed. Check your internet connection and run this again."
}

# Runs shell commands as root behind one macOS password dialog.
run_as_admin() { # <command string>
  osascript - "$1" <<'EOF' >/dev/null
on run argv
  do shell script (item 1 of argv) with administrator privileges
end run
EOF
}
