# shellcheck shell=bash
# Running SQL, starting and stopping the server (the app's switch).
# Sourced by setup.sh; defines functions only.

sql() { # sql <query>: runs as sa inside the container
  docker exec -e SQLCMDPASSWORD="$PASSWORD" "$NAME" "$SQLCMD" -C -S localhost -U sa -b -h -1 -W -Q "SET NOCOUNT ON; $1"
}

DOCKER_STUCK="Docker isn't responding. Quit Docker Desktop from its menu bar icon, open it again, then try again."

# The sa password: the saved file, or the one the container was created with
# if that file is gone. Fails when neither has one.
saved_password() {
  local pw
  pw=$(cat "$PW_FILE" 2>/dev/null) || pw=""
  if [ -z "$pw" ]; then
    pw=$(docker container inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null | sed -n 's/^MSSQL_SA_PASSWORD=//p') || pw=""
  fi
  [ -n "$pw" ] && printf '%s' "$pw"
}

# Starts Docker Desktop (or colima) if it isn't running and waits for it.
ensure_docker() {
  local rc=0
  docker_up || rc=$?
  ((rc)) || return 0
  ((rc != 124)) || die "$DOCKER_STUCK"
  say "Starting Docker"
  if [ -d "$DOCKER_APP" ]; then open -ga Docker
  elif command -v colima >/dev/null; then colima start >/dev/null 2>&1 || true
  else die "Docker isn't installed."; fi
  wait_for 180 docker_up || die "Docker didn't start. Open Docker Desktop, wait until it says it's running, then try again."
}

# Keeps Docker from starting SQL Server when Docker itself starts (after a Mac
# restart). When it does, the editor's SQL extension sees it running and logs in
# before SQL Server is ready, which fails. Left stopped, the extension (or Start)
# starts it and waits until it's ready. Not on-failure: Docker applies that at
# its own start too. For containers made by SQLPilot 0.4 and older.
no_autostart() { docker update --restart no "$NAME" >/dev/null 2>&1 || true; }

# docker start, with a reason the student can act on when it fails.
start_container() {
  local err
  no_autostart
  err=$(docker start "$NAME" 2>&1 >/dev/null) && return 0
  log_line "docker start: $err"
  case $err in
    *"No such container"*) die "The database is missing. Use Repair to set it up again." ;;
    *"address already in use"* | *"port is already allocated"*)
      die "Another app is using port $(container_port), so SQL Server can't start. Quit it (often another SQL Server), then try again." ;;
    *) die "SQL Server couldn't start: $err" ;;
  esac
}

# Copies the container's last log lines into the log (and Terminal), so a
# problem report shows why SQL Server stopped.
log_container_tail() {
  { docker logs --tail 30 "$NAME" 2>&1 || true; } | while IFS= read -r line; do
    log_line "  $line"
    [ -n "$UI" ] || printf '    %s\n' "$line"
  done
}

# Turns the database on: starts Docker if needed, then the container, then
# waits until SQL Server accepts logins.
server_start() {
  if [ ! -f "$PW_FILE" ]; then
    local rc=0
    docker_up || rc=$?
    ((rc != 124)) || die "$DOCKER_STUCK"
    ((rc == 0)) || die "The database isn't set up yet. If it was, use Repair."
  fi
  ensure_docker
  recover_swap
  PASSWORD=$(saved_password) || die "The database isn't set up yet. If it was, use Repair."
  if [ ! -f "$PW_FILE" ]; then
    (umask 077 && mkdir -p "$CONFIG_DIR" && printf '%s' "$PASSWORD" >"$PW_FILE")
    warn "Recovered the saved password"
  fi
  say "Starting SQL Server"
  start_container
  local end=$((SECONDS + 180))
  while ((SECONDS < end)); do
    if sql 'SELECT 1' >/dev/null 2>&1; then say "Ready"; return 0; fi
    if [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" != true ]; then
      log_container_tail
      die "SQL Server stopped while starting. Use Repair, or copy a problem report for help."
    fi
    sleep 0.5
  done
  die "SQL Server is taking too long to start."
}

# Turns everything off: SQL Server, then Docker, which gives its RAM back.
server_stop() {
  docker_up || return 0
  stop_container
  stop_docker
  say "Stopped"
}

# Quits Docker, unless it's running someone else's containers. Waits until it's
# gone, so a Start right after doesn't meet a Docker that is still quitting.
stop_docker() {
  local running
  running=$(docker ps -q 2>/dev/null) || return 0
  if [ -n "$running" ]; then say "Docker stays on: other containers are using it"; return 0; fi
  say "Stopping Docker"
  if docker context show 2>/dev/null | grep -q colima; then colima stop >/dev/null 2>&1 || true; return 0; fi
  quit_docker_desktop || say "Docker stays on: quit it from its menu bar icon"
}

# Asks SQL Server to shut down: it saves everything and exits in about a second.
# It ignores docker stop's signal under Rosetta, so that alone takes the whole
# timeout and ends in a kill (exit 137). It's the fallback for when SQL Server
# can't be asked: still starting, a changed sa password, or a long query.
stop_container() {
  no_autostart # or an older container's policy starts it again
  if PASSWORD=$(saved_password); then bounded 30 sql "SHUTDOWN" >/dev/null 2>&1 || true; fi
  docker stop -t 30 "$NAME" >/dev/null 2>&1 || true
}
