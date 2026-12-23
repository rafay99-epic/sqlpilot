# shellcheck shell=bash
# Read-only health report the app renders (setup.sh status).
# Sourced by setup.sh; defines functions only.

# Prints one "check|id|ok/bad/off/info|label|detail" line per part, then
# "state|notinstalled/broken/off/starting/on", plus "reason|..." when broken,
# "minor|..." for problems that don't stop the server, "editors|..." (the
# installed ones: vscode, cursor, both or none) and "port|...".
# Read-only: never installs or changes anything.
status_report() {
  local issues=() minor=() state docker_ok=0 container=unknown port=""
  emit_check() { printf 'check|%s|%s|%s|%s\n' "$@"; }

  if [ "$(uname -m)" = arm64 ]; then
    if [ -e /Library/Apple/usr/libexec/oah/libRosettaRuntime ]; then emit_check rosetta ok "Rosetta 2" "installed"
    else emit_check rosetta bad "Rosetta 2" "missing"; issues+=("Rosetta isn't installed."); fi
  fi

  local docker_rc=0
  docker_up || docker_rc=$?
  if ((docker_rc == 0)); then
    docker_ok=1
    emit_check docker ok "Docker" "running"
  elif ((docker_rc == 124)); then
    emit_check docker bad "Docker" "not responding"; issues+=("$DOCKER_STUCK")
  elif [ -d "$DOCKER_APP" ] || command -v colima >/dev/null; then
    emit_check docker off "Docker" "not running"
  else
    emit_check docker bad "Docker" "not installed"; issues+=("Docker isn't installed.")
  fi

  if ((docker_ok)); then
    container=$(docker container inspect -f '{{.State.Status}}' "$NAME" 2>/dev/null) || container=missing
  fi
  case "$container" in
    running)
      PASSWORD=$(saved_password) || PASSWORD=""
      local version
      if [ -n "$PASSWORD" ] && version=$(sql "SELECT CAST(SERVERPROPERTY('ProductVersion') AS varchar)" 2>/dev/null | head -1); then
        emit_check server ok "SQL Server" "$version"
        container=ready
      else
        emit_check server off "SQL Server" "starting"
      fi ;;
    missing)
      emit_check server bad "SQL Server" "not set up"
      if [ -f "$PW_FILE" ]; then issues+=("The database was removed."); fi ;;
    unknown) emit_check server off "SQL Server" "off" ;;
    *) emit_check server off "SQL Server" "off" ;;
  esac
  if ((docker_ok)) && [ "$container" != missing ]; then
    local limits
    limits=$(docker container inspect -f '{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}}' "$NAME" 2>/dev/null) || limits="0 0"
    emit_check limits info "Memory and CPU" "$(( ${limits% *} / 1048576 )) MB, $(( ${limits#* } / 1000000000 )) CPUs"
    port=$(container_port) || port=""
  fi

  if command -v dotnet >/dev/null; then emit_check dotnet ok ".NET SDK" "$(dotnet --version 2>/dev/null)"
  else emit_check dotnet bad ".NET SDK" "missing"; minor+=(".NET isn't installed."); fi
  if [ -n "$(ls -d "$HOME"/.dotnet/tools/dotnet-ef 2>/dev/null)" ]; then emit_check ef ok "dotnet-ef" "installed"
  else emit_check ef bad "dotnet-ef" "missing"; minor+=("dotnet-ef isn't installed."); fi
  [ -n "$port" ] || port=$(sed -n 's/^Server: *localhost,//p' "$CONFIG_DIR/connection.txt" 2>/dev/null) || port=""
  PORT=${port:-$PORT}
  # Only ask a Docker that answered, so a stuck one costs one timeout, not two.
  if ((docker_ok)); then PASSWORD=$(saved_password) || PASSWORD=""; else PASSWORD=$(cat "$PW_FILE" 2>/dev/null) || PASSWORD=""; fi
  if [ ! -f "$PW_FILE" ] && [ -n "$PASSWORD" ]; then minor+=("The saved password is missing.") ; fi
  local editors editor name
  editors=$(installed_editors)
  for editor in $editors; do
    name=$(editor_name "$editor")
    if ! ls -d "$(editor_extensions "$editor")"/ms-mssql.mssql-* >/dev/null 2>&1; then
      emit_check "$editor" bad "$name" "SQL Server extension missing"; minor+=("The SQL editor in $name isn't set up.")
      continue
    fi
    case $(editor_connection_state "$editor") in
      current) emit_check "$editor" ok "$name" "connected" ;;
      stale) emit_check "$editor" bad "$name" "connection out of date"; minor+=("$name's saved connection is out of date.") ;;
      unreadable) emit_check "$editor" bad "$name" "settings.json has an error"; minor+=("$name's settings.json has an error. Open it in $name to fix it.") ;;
      *) emit_check "$editor" bad "$name" "not connected"; minor+=("$name isn't connected to the database.") ;;
    esac
  done
  if [ -z "$editors" ]; then emit_check editor bad "SQL editor" "missing"; minor+=("The SQL editor isn't installed."); fi
  if [ -x "$CONFIG_DIR/bin/$HELPER" ]; then emit_check helper ok "$HELPER command" "installed"
  else emit_check helper bad "$HELPER command" "missing"; minor+=("The $HELPER command is missing."); fi

  if [ ! -f "$PW_FILE" ] && { [ "$container" = missing ] || [ "$container" = unknown ]; }; then state=notinstalled
  elif ((${#issues[@]})); then state=broken
  elif [ "$container" = ready ]; then state=on
  elif [ "$container" = running ]; then state=starting
  else state=off
  fi
  log_line "$state${issues[0]:+: ${issues[0]}}"
  echo "state|$state"
  if ((${#issues[@]})); then echo "reason|${issues[0]}"; fi
  if ((${#minor[@]})); then echo "minor|${minor[0]}"; fi
  echo "editors|$editors"
  echo "port|$PORT"
}
