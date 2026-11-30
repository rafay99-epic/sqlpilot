# shellcheck shell=bash
# setup.sh upgrade: the app runs it once after updating itself, so the
# student's tools move forward with it. Updates what's there, never installs
# anything new. Sourced by setup.sh; defines functions only.

run_upgrade() {
  take_lock
  STEP_TOTAL=3
  step "Updating the SQL editor"
  # Extensions only: the saved connections already point at the one server.
  local editor app
  for editor in $(installed_editors); do
    app=$(editor_app "$editor") && install_editor_extensions "$editor" "$app"
  done
  [ -n "$(installed_editors)" ] || say "No SQL editor installed"
  step "Updating dotnet-ef"
  install_dotnet_ef
  step "Updating SQL Server"
  upgrade_sql_server
}

# Pulls the newest SQL Server 2022 image and, when it changed, moves the
# container onto it: same port, limits and volume, so every database stays.
# SQL Server upgrades them on its first start. The old container is kept until
# the new one is ready, and comes back if it never gets there. The server ends
# on or off, as it was. Docker not running means no image update this time.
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

  port=$(docker container inspect -f '{{(index (index .HostConfig.PortBindings "1433/tcp") 0).HostPort}}' "$NAME")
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
    docker logs --tail 20 "$NAME" 2>&1 | while IFS= read -r line; do log_line "  $line"; done
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker rename "$NAME-previous" "$NAME"
    warn "The newer SQL Server didn't start, so the previous version is back."
    if ((was_running)); then docker start "$NAME" >/dev/null; fi
    return 0
  fi
  if ((!was_running)); then docker stop -t 60 "$NAME" >/dev/null; fi
}

# Ready per SQL Server's own log ("Recovery is complete", logged once every
# database, upgrade scripts included, is up), so it works even if the student
# changed the sa password.
sql_server_up() {
  [ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" = true ] \
    && docker logs "$NAME" 2>&1 | grep -q "Recovery is complete"
}
