# shellcheck shell=bash
# setup.sh upgrade, run once by the app after it updates. Updates what's installed, adds nothing.

run_upgrade() {
  take_lock
  STEP_TOTAL=3
  step "Updating the SQL editor"
  local editors="" editor app
  [ -n "${SQLSETUP_SKIP_APPS:-}" ] || editors=$(installed_editors)
  for editor in $editors; do
    app=$(editor_app "$editor") && install_editor_extensions "$editor" "$app"
  done
  [ -n "$editors" ] || say "No SQL editor installed"
  step "Updating dotnet-ef"
  install_dotnet_ef
  step "Updating SQL Server"
  upgrade_sql_server
}

upgrade_sql_server() {
  local state was_running=0 old new port mem cpus
  if ! docker_up; then say "Docker isn't running, so SQL Server stays on its current version"; return 0; fi
  state=$(docker container inspect -f '{{.State.Status}}' "$NAME" 2>/dev/null) || { say "SQL Server isn't set up"; return 0; }
  PASSWORD=$(cat "$PW_FILE" 2>/dev/null) || { warn "The saved password is missing, so SQL Server wasn't updated."; return 0; }
  [ "$state" = running ] && was_running=1

  say "Checking for a newer SQL Server 2022 (an update is about 1.5 GB)..."
  if ! docker pull --platform linux/amd64 "$IMAGE" >/dev/null 2>&1; then
    warn "Could not download the newest SQL Server, so it stays on its current version."
    return 0
  fi
  old=$(docker container inspect -f '{{.Image}}' "$NAME")
  new=$(docker image inspect -f '{{.Id}}' "$IMAGE")
  if [ "$old" = "$new" ]; then ok "SQL Server is up to date"; return 0; fi

  port=$(container_port)
  mem=$(docker container inspect -f '{{.HostConfig.Memory}}' "$NAME")
  cpus=$(docker container inspect -f '{{.HostConfig.NanoCpus}}' "$NAME")
  say "Moving SQL Server to the newer version (databases are kept)..."
  docker stop -t 60 "$NAME" >/dev/null 2>&1 || true
  docker rename "$NAME" "$NAME-previous" || { warn "Could not update SQL Server."; return 0; }
  if create_container "$port" "${mem}b" "$((cpus / 1000000000))" && docker start "$NAME" >/dev/null && wait_for 300 sql_server_up; then
    docker rm -f "$NAME-previous" >/dev/null
    docker image rm "$old" >/dev/null 2>&1 || true
    ok "SQL Server updated"
  else
    { docker logs --tail 20 "$NAME" 2>&1 || true; } | while IFS= read -r line; do log_line "  $line"; done
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker rename "$NAME-previous" "$NAME"
    warn "The newer SQL Server didn't start, so the previous version is back."
    if ((was_running)); then docker start "$NAME" >/dev/null; fi
    return 0
  fi
  if ((!was_running)); then docker stop -t 60 "$NAME" >/dev/null; fi
}

# Log-based so it works even if the student changed the sa password.
sql_server_up() {
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ] \
    && docker logs "$NAME" 2>&1 | grep -q "Recovery is complete"
}
