# shellcheck shell=bash
# setup.sh upgrade, run once by the app after it updates. Updates what's installed, adds nothing.

run_upgrade() {
  take_lock
  STEP_TOTAL=3
  step "Updating the SQL editor"
  local editors="" editor app
  [ -n "${SQLSETUP_SKIP_APPS:-}" ] || editors=$(installed_editors)
  for editor in $editors; do
    # Editors update their own extensions, so only a missing one is worth the
    # download: Start is disabled while this runs.
    if has_extension "$editor" ms-mssql.mssql && has_extension "$editor" "$(editor_csharp "$editor")"; then
      ok "$(editor_name "$editor"): extensions installed"
    else
      app=$(editor_app "$editor") && install_editor_extensions "$editor" "$app"
    fi
  done
  [ -n "$editors" ] || say "No SQL editor installed"
  step "Updating command-line tools"
  install_helper
  install_dotnet_ef
  step "Updating SQL Server"
  upgrade_sql_server
}

upgrade_sql_server() {
  local state was_running=0 old new port mem cpus
  if ! docker_up; then say "Docker isn't running, so SQL Server stays on its current version"; return 0; fi
  recover_swap
  state=$(docker container inspect -f '{{.State.Status}}' "$NAME" 2>/dev/null) || { say "SQL Server isn't set up"; return 0; }
  PASSWORD=$(saved_password) || { warn "The saved password is missing, so SQL Server wasn't updated."; return 0; }
  [ "$state" = running ] && was_running=1
  no_autostart

  say "Checking for a newer SQL Server 2022 (an update is about 1.5 GB)..."
  if ! docker pull --platform linux/amd64 "$IMAGE" >/dev/null 2>&1; then
    warn "Could not download the newest SQL Server, so it stays on its current version."
    return 0
  fi
  old=$(docker container inspect -f '{{.Image}}' "$NAME")
  new=$(docker image inspect -f '{{.Id}}' "$IMAGE")
  if [ "$old" = "$new" ]; then ok "SQL Server is up to date"; return 0; fi

  port=$(container_port) || port=""
  mem=$(docker container inspect -f '{{.HostConfig.Memory}}' "$NAME")
  cpus=$(docker container inspect -f '{{.HostConfig.NanoCpus}}' "$NAME")
  if [ -z "$port" ] || [ "${mem:-0}" = 0 ] || [ "${cpus:-0}" = 0 ]; then
    warn "SQL Server's container has no port or limits, so it stays on its current version."
    return 0
  fi
  say "Moving SQL Server to the newer version (databases are kept)..."
  stop_container
  if ! docker rename "$NAME" "$NAME-previous"; then
    if ((was_running)); then docker start "$NAME" >/dev/null 2>&1 || true; fi
    warn "Could not update SQL Server; it tries again next launch."
    return 1
  fi
  if create_container "$port" "${mem}b" "$((cpus / 1000000000))" && docker start "$NAME" >/dev/null && sql_server_ready; then
    docker rm -f "$NAME-previous" >/dev/null 2>&1 || warn "Couldn't remove the previous SQL Server container; the next update cleans it up."
    docker image rm "$old" >/dev/null 2>&1 || true
    ok "SQL Server updated"
  else
    log_container_tail
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker rename "$NAME-previous" "$NAME"
    warn "The newer SQL Server didn't start, so the previous version is back."
    if ((was_running)); then docker start "$NAME" >/dev/null; fi
    return 0
  fi
  if ((!was_running)); then stop_container; fi
}

# A swap cut off midway leaves "<name>-previous". The current container wins
# when it exists; data lives on the volume either way.
recover_swap() {
  docker container inspect "$NAME-previous" >/dev/null 2>&1 || return 0
  if docker container inspect "$NAME" >/dev/null 2>&1; then
    docker rm -f "$NAME-previous" >/dev/null 2>&1 || true
  else
    docker rename "$NAME-previous" "$NAME"
    warn "Recovered SQL Server from an update that didn't finish."
  fi
}

# Up to 5 minutes; gives up as soon as the container exits. Log-based so it works
# even if the student changed the sa password. Captured, not piped: grep -q
# closing early fails the pipe under pipefail.
sql_server_ready() {
  local i
  for ((i = 0; i < 150; i++)); do
    [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ] || return 1
    case $(docker logs "$NAME" 2>&1) in *"Recovery is complete"*) return 0 ;; esac
    sleep 2
  done
  return 1
}
