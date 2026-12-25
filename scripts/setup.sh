#!/bin/bash
# SQLPilot's engine: a local SQL Server for .NET coursework on any Mac.
# Installs whatever is missing (Rosetta, Docker Desktop, .NET SDK, and VS Code
# or Cursor if neither is there) behind one password prompt, runs SQL Server
# 2022 sized to this Mac's RAM and CPUs, connects the SQL Server extension in
# every installed editor, and installs the `sqlserver` helper. Safe to re-run: it reuses the container and password and fixes
# whatever is missing, which is what the app's Repair button does.
#
#   setup.sh [setup]   install or repair (default)
#   setup.sh status    read-only health report for the app
#   setup.sh start     turn the database on
#   setup.sh stop      turn it off, and Docker too if nothing else uses it
#   setup.sh editors   download what an editor would otherwise fetch on its
#                      first connection
#   setup.sh upgrade   after an app update: missing extensions, newest dotnet-ef and
#                      SQL Server 2022 image, databases kept
#   setup.sh databases, backup, restore, run, sample
#                      the app's Databases tab, see lib/databases.sh
#
# Overrides: MSSQL_SA_PASSWORD, MSSQL_PORT, MSSQL_CONTAINER, MSSQL_IMAGE,
#            MSSQL_MEMORY_MB, MSSQL_CPUS (integer), SQLSETUP_SKIP_APPS=1,
#            SQLSETUP_EDITOR=vscode|cursor (which to install if neither is),
#            SQLSETUP_UI=1 (app output mode, see lib/ui.sh),
#            SQLPILOT_CHANNEL=stable|dev (set by the app, see below)
#
# Logs: ~/Library/Logs/SQLPilot/YYYY-MM-DD.log (shared with the app, kept 14 days)
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Stable is the released app (and Terminal use). Dev is a local debug build: it
# gets its own container, port, password, helper, logs and editor profile, so
# testing it never touches the real server.
case "${SQLPILOT_CHANNEL:-stable}" in
  stable) APP_NAME=SQLPilot SUFFIX="" DEFAULT_PORT=1433 ;;
  dev) APP_NAME="SQLPilot Dev" SUFFIX=-dev DEFAULT_PORT=14333 ;;
  *) echo "SQLPILOT_CHANNEL must be stable or dev" >&2; exit 2 ;;
esac
APP_DEFAULTS="com.syntaxlabtechnology.sqlpilot${SUFFIX/-/.}"
HELPER="sqlserver$SUFFIX"
PROFILE="Local SQL Server${SUFFIX:+ (Dev)}"

IMAGE="${MSSQL_IMAGE:-mcr.microsoft.com/mssql/server:2022-latest}"
NAME="${MSSQL_CONTAINER:-sqlserver$SUFFIX}"
PORT="${MSSQL_PORT:-$DEFAULT_PORT}"
VOLUME="${NAME}-data"
CONFIG_DIR="$HOME/.sqlserver-mac$SUFFIX"
PW_FILE="$CONFIG_DIR/sa_password"
LOCK_DIR="$CONFIG_DIR/.lock"
DOCKER_APP=/Applications/Docker.app
DOCKER_SETTINGS="$HOME/Library/Group Containers/group.com.docker/settings-store.json"
SQLCMD=/opt/mssql-tools18/bin/sqlcmd
DOTNET_CHANNEL=10.0

# SQL Server refuses to start below 2 GB; it uses 80% of the container limit.
MIN_SQL_MB=2560
# Room the Docker VM needs on top of the container (kernel, dockerd).
VM_OVERHEAD_MB=768
# Docker Desktop + SQL Server image + .NET SDK + an editor, with headroom.
MIN_FREE_GB=8

# Apps launched from Finder get a bare PATH.
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/share/dotnet:/Applications/Docker.app/Contents/Resources/bin:$HOME/.dotnet/tools:$CONFIG_DIR/bin:$PATH"

for lib in "$SCRIPT_DIR"/lib/*.sh; do
  # shellcheck source=/dev/null
  . "$lib"
done

# Full install or repair.
run_setup() {
  check_mac
  take_lock
  step "Installing what's missing"
  NEW_DOCKER=0
  install_missing "$ARCH"
  start_docker
  fit_docker_vm
  start_sql_server
  setup_tools
  finish
}

# Sourcing (tests) loads the functions without running anything.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-setup}" in
    setup)  log_begin setup; run_setup ;;
    # The app waits on status, so no docker call in it may hang.
    status) LOG_TAG=status; docker() { bounded 20 command docker "$@"; }; status_report ;;
    start)  log_begin start; server_start ;;
    stop)   log_begin stop; server_stop ;;
    editors) LOG_TAG=editors; prepare_editors ;;
    upgrade) log_begin upgrade; run_upgrade ;;
    databases) LOG_TAG=databases; docker() { bounded 20 command docker "$@"; }; list_databases ;;
    backup | restore | run) log_begin "$1"; take_lock; helper_job "$@" ;;
    sample) log_begin sample; take_lock; add_sample ;;
    *) echo "usage: setup.sh [setup|status|start|stop|editors|upgrade|databases|backup|restore|run|sample]" >&2; exit 2 ;;
  esac
fi
