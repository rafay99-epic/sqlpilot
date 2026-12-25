#!/bin/bash
# Fast tests for scripts/setup.sh that need no Docker: sizing, the fresh-Mac
# install plan, the editor settings merge, status on a fresh Mac, and logging.
# CI runs these on every PR; tests/stress.sh runs them first, then the Docker parts.
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SETUP="$ROOT/scripts/setup.sh"
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
# Sourced setup.sh functions log to $HOME; keep that out of the real log.
export HOME="$SANDBOX/home"
mkdir -p "$HOME"
fails=0
# Throwaway values made at run time, so the tests carry no password literals.
PW="pw-$RANDOM$RANDOM"
PW2="pw-$RANDOM$RANDOM"

pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fails=$((fails + 1)); }
check() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

echo "Sizing plan per Mac (RAM GB, CPUs -> container MB, CPUs, Docker VM MB)"
plan() { (source "$SETUP" && plan_resources "$1" "$2"); }
for spec in "8 8" "16 10" "18 12" "24 8" "36 14" "64 16" "128 24"; do
  printf '    %-7s -> %s\n' "$spec" "$(plan $spec)"
done
check "8 GB Mac stays at the 2.5 GB SQL Server floor" [ "$(plan 8 8)" = "2560 2 3584" ]
check "16 GB / 10 CPU gets 4 GB, 5 CPUs" [ "$(plan 16 10)" = "4096 5 5120" ]
check "CPUs capped at 6" [ "$(plan 128 24)" = "8192 6 9216" ]

echo "Fresh Mac: what gets installed (downloads and password prompt stubbed)"
fresh_plan() {
  (
    source "$SETUP"
    DOCKER_APP=/nonexistent NEW_DOCKER=0
    docker_up() { return 1; }
    # HAVE_EDITOR=cursor pretends Cursor is installed; by default no editor is.
    editor_app() { [ "$1" = "${HAVE_EDITOR:-}" ] && echo "/Applications/$1.app"; }
    command() { if [ "$1" = -v ] && { [ "$2" = colima ] || [ "$2" = dotnet ]; }; then return 1; fi; builtin command "$@"; }
    download() { echo "download: $3"; : >"$2"; }
    hdiutil() { if [ "$1" = attach ]; then printf '/dev/disk9s1\tApple_HFS\t/Volumes/Docker\n'; fi; }
    run_as_admin() { echo "admin: $1"; }
    ditto() { :; }
    spctl() { [ -z "${SPCTL_FAIL:-}" ]; }
    install_missing arm64
    echo "NEW_DOCKER=$NEW_DOCKER"
  ) </dev/null 2>&1 # no Terminal, so no "which editor?" prompt
}
plan_out=$(fresh_plan)
echo "$plan_out" | sed 's/^/    /'
check "downloads Docker Desktop, .NET SDK and VS Code" eval '[ "$(echo "$plan_out" | grep -c "^download:")" = 3 ] && echo "$plan_out" | grep -q "^download: VS Code"'
check "one password prompt for every root step" eval '[ "$(echo "$plan_out" | grep -c "^admin:")" = 1 ]'
check "Docker installed with its license pre-accepted" eval 'echo "$plan_out" | grep -q "/Volumes/Docker/Docker.app/Contents/MacOS/install --accept-license --user=$USER && installer -pkg"'
check "fresh Docker gets VM sizing before first launch" eval 'echo "$plan_out" | grep -q "NEW_DOCKER=1"'

cursor_plan=$(SQLSETUP_EDITOR=cursor fresh_plan)
check "with no editor, installs the one picked (Cursor)" eval 'echo "$cursor_plan" | grep -q "^download: Cursor" && ! echo "$cursor_plan" | grep -q "^download: VS Code"'
unsigned=$(SQLSETUP_EDITOR=cursor SPCTL_FAIL=1 fresh_plan)
check "a Cursor download that fails Gatekeeper is not installed" eval 'echo "$unsigned" | grep -q "didn.t pass macOS.s security check" && ! echo "$unsigned" | grep -q "Cursor installed"'
have_cursor=$(HAVE_EDITOR=cursor fresh_plan)
check "an installed Cursor counts: no VS Code download" eval '! echo "$have_cursor" | grep -q "^download: VS Code"'

echo "Editor connection"
vs="$SANDBOX/vscode-settings.json"
cat >"$vs" <<'JSONC'
{
  // my editor setup
  "editor.fontSize": 14,
  "http.proxy": "http://example.com//not-a-comment", /* block, comment */
  "mssql.connections": [
    { "profileName": "Work", "server": "db.example.com", "user": "me", }, // trailing
  ],
}
JSONC
vsc() { (source "$SETUP"; PORT=1433; NAME=sqlserver; PASSWORD=$PW; add_editor_connection "$vs"); }
r1=$(vsc); r2=$(vsc)
names=$(osascript -l JavaScript -e "JSON.parse(\$.NSString.stringWithContentsOfFileEncodingError('$vs', 4, null).js)['mssql.connections'].map(c => c.profileName).join(',')")
check "adds Local SQL Server to a JSONC settings file, keeps other settings" eval "[ '$r1' = updated ] && grep -q '\"editor.fontSize\": 14' '$vs' && grep -q 'example.com//not-a-comment' '$vs' && [ '$names' = 'Work,Local SQL Server' ]"
check "second run leaves settings untouched" [ "$r2" = unchanged ]
check "original settings backed up" grep -q 'my editor setup' "$vs.bak-sqlserver-setup"
conn() { (source "$SETUP"; NAME=$1 PORT=$2 PASSWORD=$3; editor_settings() { echo "$vs"; }; editor_connection_state vscode); }
check "health sees a saved connection as current, or stale after a port change" eval '[ "$(conn sqlserver 1433 "$PW")" = current ] && [ "$(conn sqlserver 14330 "$PW")" = stale ] && [ "$(conn other 1433 "$PW")" = missing ]'
pw_back=$( (source "$SETUP"; NAME=pw PORT=1 PASSWORD=$'a"b\\c\tf\fz'; add_editor_connection "$SANDBOX/pw.json" >/dev/null)
  osascript -l JavaScript -e "JSON.parse(\$.NSString.stringWithContentsOfFileEncodingError('$SANDBOX/pw.json', 4, null).js)['mssql.connections'][0].password")
check "any password survives into the profile exactly" [ "$pw_back" = $'a"b\\c\tf\fz' ]
printf '{ "mssql.connections": { "not": "a list" } }' >"$SANDBOX/odd.json"
odd=$( (source "$SETUP"; NAME=sqlserver PORT=1433 PASSWORD=$PW; add_editor_connection "$SANDBOX/odd.json") )
check "a hand-edited mssql.connections that isn't a list is replaced, not a crash" [ "$odd" = updated ]
printf '{ "broken": ' >"$SANDBOX/bad.json"
bad=$( (source "$SETUP"; NAME=sqlserver PORT=1433 PASSWORD=$PW; editor_settings() { echo "$SANDBOX/bad.json"; }; printf '{"x":"sqlserver-mac-sqlserver"' >"$SANDBOX/bad.json"; editor_connection_state vscode) )
check "a settings.json that doesn't parse is reported as unreadable, not stale" [ "$bad" = unreadable ]
sed -i '' "s/\"password\": \"$PW\"/\"password\": \"\"/" "$vs"
check "a password the extension moved to the Keychain still counts as current" [ "$(conn sqlserver 1433 "$PW2")" = current ]

both=$(
  source "$SETUP"
  PORT=14330 NAME=sqlserver PASSWORD=$PW
  editor_app() { echo "/Applications/$1.app"; }
  editor_cli() { echo /usr/bin/true; }
  for e in vscode cursor; do setup_editor "$e" "$(editor_app "$e")"; done >/dev/null 2>&1
  for e in vscode cursor; do
    osascript -l JavaScript -e "JSON.stringify(JSON.parse(\$.NSString.stringWithContentsOfFileEncodingError('$(editor_settings "$e")', 4, null).js)['mssql.connections'])"
  done
)
check "VS Code and Cursor get the same connection to the one SQL Server" eval '[ "$(echo "$both" | sort -u | wc -l | tr -d " ")" = 1 ] && echo "$both" | head -1 | grep -q "localhost,14330"'
upgrade_editors=$(
  source "$SETUP"
  editor_app() { echo "/Applications/$1.app"; }
  editor_cli() { echo /usr/bin/true; }
  PASSWORD="" PORT=1433
  take_lock() { :; }
  install_dotnet_ef() { :; }
  upgrade_sql_server() { :; }
  run_upgrade >/dev/null 2>&1
  grep -o '"password": "[^"]*"' "$(editor_settings cursor)"
)
check "the upgrade pass leaves the saved connections alone" eval 'echo "$upgrade_editors" | grep -q "\"password\": \"$PW\""'

echo "Status and logs"
fresh_home=$(mktemp -d)
check "status says not installed on a fresh Mac" eval '[ "$(env HOME="$fresh_home" MSSQL_CONTAINER=sqlunit-none SQLSETUP_UI=1 /bin/bash "$SETUP" status | sed -n "s/^state|//p")" = notinstalled ]'
env HOME="$fresh_home" MSSQL_CONTAINER=sqlunit-none SQLSETUP_UI=1 /bin/bash "$SETUP" start >/dev/null 2>&1
today="$fresh_home/Library/Logs/SQLPilot/$(date +%F).log"
check "each run lands in today's log with its error and exit code" eval "grep -q '\[setup start\] start' '$today' && grep -q 'ERROR: The database isn.t set up yet.' '$today' && grep -q '\[setup start\] exit 1' '$today'"
check "status adds one state line to the log" grep -q '\[setup status\] notinstalled' "$today"
rm -rf "$fresh_home"

echo "When things go wrong"
t0=$SECONDS
stuck=$( (source "$SETUP"; bounded 1 sleep 30 || echo "rc=$?") )
check "a command that hangs is given up on (exit 124), not waited on forever" eval '[ "$stuck" = rc=124 ] && ((SECONDS - t0 < 10))'
hung=$( (source "$SETUP"; PW_FILE="$SANDBOX/pw-hung"; echo pw >"$PW_FILE"; docker_up() { return 124; }; installed_editors() { :; }; status_report) 2>/dev/null)
check "status reports a stuck Docker as broken, with what to do" eval 'echo "$hung" | grep -q "^check|docker|bad|Docker|not responding" && echo "$hung" | grep -q "^state|broken" && echo "$hung" | grep -q "^reason|Docker isn.t responding. Quit Docker Desktop"'
lock_run() { (source "$SETUP"; mkdir -p "$LOCK_DIR"; echo "$1" >"$LOCK_DIR/pid"; take_lock && echo took) 2>&1; }
check "a lock whose PID is now another program (after a restart) doesn't block setup" eval '[ "$(lock_run $$)" = took ]'
bash -c 'sleep 30; :' setup.sh &
busy=$!
sleep 1 # until it has become bash setup.sh
blocked=$(lock_run "$busy")
check "a lock held by a running setup.sh still blocks a second one" eval 'echo "$blocked" | grep -q "already running"'
kill "$busy" 2>/dev/null; wait "$busy" 2>/dev/null
recovered=$( (source "$SETUP"; PW_FILE="$SANDBOX/no-such-file"
  docker() { [ "$1 $2" = "container inspect" ] && printf 'PATH=/usr/bin\nMSSQL_SA_PASSWORD=%s\nACCEPT_EULA=Y\n' "$PW"; }
  saved_password) )
check "a deleted password file is recovered from the container" [ "$recovered" = "$PW" ]
busy_port_docker() {
  if [ "$1" = start ]; then echo "Error: driver failed: Bind for 127.0.0.1:1433 failed: port is already allocated" >&2; return 1; fi
  echo 1433
}
port_err=$( (source "$SETUP"; docker() { busy_port_docker "$@"; }; start_container) 2>&1)
check "SQL Server blocked by a busy port says so, not that the database is missing" eval 'echo "$port_err" | grep -q "Another app is using port 1433"'

(source "$SETUP"; docker() { echo "$*" >>"$SANDBOX/start.log"; }; start_container)
check "Start stops Docker from starting SQL Server by itself, before starting it" [ "$(cat "$SANDBOX/start.log")" = $'update --restart no sqlserver\nstart sqlserver' ]
made=$( (source "$SETUP"; PASSWORD=$PW; docker() { echo "$*" >&2; }; create_container 1433 2560m 2) 2>&1)
check "a new container doesn't start with Docker" eval 'echo "$made" | grep -q -- "--restart no "'

quit_docker() { # <running container ids>
  (source "$SETUP"; docker_up() { :; }; saved_password() { return 1; }
    docker() { case "$1" in ps) [ -z "$others" ] || echo "$others" ;; *) echo "$*" >>"$SANDBOX/stop.log" ;; esac; }
    others=$1; : >"$SANDBOX/stop.log"; server_stop >/dev/null)
  grep -q "^desktop stop" "$SANDBOX/stop.log"
}
check "Stop quits Docker too" quit_docker ""
check "Stop leaves Docker on while other containers run" eval '! quit_docker abc123'
old_docker=$( (source "$SETUP"; docker_up() { :; }; saved_password() { return 1; }; osascript() { echo "osascript $*"; }
  docker() { [ "$1" != desktop ]; }; server_stop) 2>&1)
check "Stop leaves a Docker without the desktop command on, and says so" eval 'echo "$old_docker" | grep -q "Docker stays on" && ! echo "$old_docker" | grep -q osascript'
mkdir -p "$SANDBOX/up/.vscode/extensions/ms-mssql.mssql-1.0" "$SANDBOX/up/.vscode/extensions/ms-dotnettools.csdevkit-1.0" "$SANDBOX/up/.cursor/extensions/ms-mssql.mssql-1.0-universal"
echo '{"ms-mssql.mssql-1.0-universal":true}' >"$SANDBOX/up/.cursor/extensions/.obsolete"
installs=$( (source "$SETUP"; HOME="$SANDBOX/up"; editor_cli() { echo "cli_$1"; }
  cli_vscode() { echo "vscode $2" >&3; }; cli_cursor() { echo "cursor $2" >&3; }
  for e in vscode cursor; do install_editor_extensions "$e" /app; done) 3>&1 >/dev/null 2>&1 | tr '\n' ',')
check "only missing extensions are installed; one that was uninstalled counts as missing" [ "$installs" = "cursor ms-mssql.mssql,cursor anysphere.csharp," ]

# Cursor's store ships only the Linux database service; VS Code's ships a portable one plus the runtime for it.
service="$SANDBOX/svc"
svc_dir() { echo "$service/.$1/extensions/ms-mssql.mssql-1.48.1/sqltoolsservice/6.0.1.1"; }
mkdir -p "$(svc_dir cursor)/Linux" "$(svc_dir vscode)/Portable" "$service/.vscode/extensions/ms-dotnettools.vscode-dotnet-runtime-3.2.0" "$service/tar"
touch "$(svc_dir vscode)/Portable/MicrosoftSqlToolsServiceLayer.dll"
touch "$service/tar/MicrosoftSqlToolsServiceLayer"; chmod +x "$service/tar/MicrosoftSqlToolsServiceLayer"
tar -czf "$service/ok.tar.gz" -C "$service/tar" .
prepare() { # <file curl "downloads", or none to fail>
  (source "$SETUP"; HOME=$service; installed_editors() { echo "vscode cursor"; }
    curl() { echo x >>"$service/downloads"; [ "$1" ] && while [ "$1" != -o ]; do shift; done; [ "$fake" != none ] && cp "$fake" "$2"; }
    fake=$1; prepare_editors) >/dev/null 2>&1
}
prepare none
check "a failed download leaves no half-installed database service" eval '[ "$(ls -A "$(svc_dir cursor)")" = Linux ]'
(source "$SETUP"; UI=1 HOME=$service; installed_editors() { echo cursor; }
  curl() { while [ "$1" != -o ]; do shift; done; sleep 1; cp "$service/ok.tar.gz" "$2"; }; prepare_editors) 2>/dev/null | head -1 >/dev/null
check "quitting the app during that download leaves nothing behind" eval '[ -z "$(ls -A "$(svc_dir cursor)" | grep sqlpilot)" ]'
rm -rf "$(svc_dir cursor)/OSX"; : >"$service/downloads"; prepare "$service/ok.tar.gz"; prepare "$service/ok.tar.gz"
check "Cursor gets the Mac database service once; VS Code already has one" eval '[ -x "$(svc_dir cursor)/OSX/MicrosoftSqlToolsServiceLayer" ] && [ "$(ls -A "$(svc_dir cursor)" | tr "\n" " ")" = "Linux OSX " ] && [ "$(wc -l <"$service/downloads" | tr -d " ")" = 1 ] && [ "$(ls "$(svc_dir vscode)")" = Portable ]'

flaky="$SANDBOX/flaky-cli"
printf '#!/bin/bash\necho x >>"%s"; [ "$(wc -l <"%s")" -ge "$OK_ON" ] || { echo "Error: socket hang up"; exit 1; }\n' "$SANDBOX/tries" "$SANDBOX/tries" >"$flaky"; chmod +x "$flaky"
install_ext() { rm -f "$SANDBOX/tries"; (source "$SETUP"; LOG_DIR="$SANDBOX/ext-log"; OK_ON=$1 add_extension cursor "$flaky" some.ext); }
check "an extension download that fails once is retried, and the reason is logged" eval 'install_ext 2 && grep -q "some.ext, try 1: Error: socket hang up" "$SANDBOX"/ext-log/*.log'
check "one that keeps failing is reported after two tries" eval '! install_ext 9 && [ "$(wc -l <"$SANDBOX/tries" | tr -d " ")" = 2 ]'
ef() { # <installed dotnet-ef version, or none>
  (source "$SETUP"; have=$1; add_to_path() { :; }
    dotnet() { case "$1 ${2:-}" in "--version ") echo 10.0.301 ;; "tool list") printf 'Package Id  Version\n'; [ "$have" = none ] || echo "dotnet-ef  $have  dotnet-ef" ;; *) echo "$2 $6" >>"$SANDBOX/ef.log" ;; esac; }
    : >"$SANDBOX/ef.log"; install_dotnet_ef; cat "$SANDBOX/ef.log") 2>&1
}
check "a dotnet-ef newer than the SDK is left alone, without a warning" eval '[ "$(ef 11.0.0 | grep -cE "update|install|Could not")" = 0 ] && ef 11.0.0 | grep -q "dotnet-ef 11.0.0"'
check "an older or missing dotnet-ef is updated or installed" eval 'ef 9.0.1 | grep -q "^update 10\.\*" && ef none | grep -q "^install 10\.\*"'

echo "Dev channel"
dev=$( (export SQLPILOT_CHANNEL=dev; source "$SETUP"; echo "$NAME $PORT $CONFIG_DIR|$LOG_DIR|$HELPER|$PROFILE|$APP_DEFAULTS") )
check "Dev gets its own container, port, config, logs, helper, editor profile and defaults" \
  [ "$dev" = "sqlserver-dev 14333 $HOME/.sqlserver-mac-dev|$HOME/Library/Logs/SQLPilot Dev|sqlserver-dev|Local SQL Server (Dev)|com.syntaxlabtechnology.sqlpilot.dev" ]
stable=$( (unset SQLPILOT_CHANNEL; source "$SETUP"; echo "$NAME $PORT $CONFIG_DIR|$HELPER|$PROFILE|$APP_DEFAULTS") )
check "Stable keeps the released names" \
  [ "$stable" = "sqlserver 1433 $HOME/.sqlserver-mac|sqlserver|Local SQL Server|com.syntaxlabtechnology.sqlpilot" ]
(export SQLPILOT_CHANNEL=dev; source "$SETUP"; add_to_path() { :; }; install_helper >/dev/null)
dev_helper="$HOME/.sqlserver-mac-dev/bin/sqlserver-dev"
check "the Dev helper drives sqlserver-dev with Dev's password and editor pick, and names itself" \
  eval "grep -q '^NAME=sqlserver-dev$' '$dev_helper' && grep -q 'mac-dev\"$' '$dev_helper' && grep -q 'defaults read com.syntaxlabtechnology.sqlpilot.dev editor' '$dev_helper' && '$dev_helper' help | grep -q '^sqlserver-dev start'"
dev_settings="$SANDBOX/dev-settings.json"
printf '{"mssql.connections":[{"id":"sqlserver-mac-sqlserver","profileName":"Local SQL Server","server":"localhost,1433"}]}' >"$dev_settings"
(export SQLPILOT_CHANNEL=dev; source "$SETUP"; PASSWORD=$PW; add_editor_connection "$dev_settings" >/dev/null)
check "a Dev setup adds its own editor profile and keeps Stable's" \
  eval "[ \"\$(osascript -l JavaScript -e 'function run(a){return JSON.parse(\$.NSString.stringWithContentsOfFileEncodingError(a[0],4,null).js)[\"mssql.connections\"].map(c=>c.profileName+\"@\"+c.server).join(\",\")}' '$dev_settings')\" = 'Local SQL Server@localhost,1433,Local SQL Server (Dev)@localhost,14333' ]"

echo "SQL Server upgrade (Docker stubbed)"
# UP=0: the container on the new image becomes ready; UP=1: it never does.
upgrade_run() {
  : >"$SANDBOX/docker.log"
  (
    source "$SETUP"
    NAME=sqlunit VOLUME=sqlunit-data PW_FILE="$SANDBOX/pw"
    echo pw >"$PW_FILE"
    docker_up() { return 0; }
    sql_server_ready() { return "$UP"; }
    docker() {
      echo "docker $*" >>"$SANDBOX/docker.log"
      if [ -n "${BROKEN:-}" ] && { [ "$1" = create ] || [ "$1" = logs ]; }; then return 1; fi
      if [ "$*" = "container inspect sqlunit-previous" ]; then [ -n "${LEFTOVER:-}" ]; return; fi
      if [ "$*" = "container inspect sqlunit" ]; then [ -z "${MISSING:-}" ]; return; fi
      case "$1 ${2:-} ${4:-}" in
        "container inspect {{.State.Status}}") echo running ;;
        "container inspect {{.Image}}") echo sha256:old ;;
        "container inspect {{.HostConfig.Memory}}") echo 4294967296 ;;
        "container inspect {{.HostConfig.NanoCpus}}") echo 4000000000 ;;
        "container inspect "*) echo 14330 ;;
        "image inspect "*) echo sha256:new ;;
      esac
    }
    upgrade_sql_server
  ) </dev/null >/dev/null 2>&1
}
UP=0 upgrade_run
check "a newer image gets a new container with the same port, limits and volume" eval 'grep -q "docker create --name sqlunit .*-p 127.0.0.1:14330:1433 -v sqlunit-data:/var/opt/mssql --memory 4294967296b --memory-swap 4294967296b --cpus 4 " "$SANDBOX/docker.log" && grep -q "docker rm -f sqlunit-previous" "$SANDBOX/docker.log"'
LEFTOVER=1 MISSING=1 UP=0 upgrade_run
check "a swap cut off midway brings the previous container back first" eval 'grep -m1 -E "rename sqlunit-previous sqlunit|pull" "$SANDBOX/docker.log" | grep -q "rename sqlunit-previous sqlunit"'
LEFTOVER=1 UP=0 upgrade_run
check "a leftover next to a working container is removed, the working one kept" eval 'grep -m1 -E "rm -f sqlunit|pull" "$SANDBOX/docker.log" | grep -q "rm -f sqlunit-previous"'
BROKEN=1 UP=1 upgrade_run
check "a failed docker create still brings the previous container back" eval 'tail -2 "$SANDBOX/docker.log" | tr "\n" " " | grep -q "docker rename sqlunit-previous sqlunit docker start sqlunit"'
UP=1 upgrade_run
check "a new container that never gets ready is replaced by the previous one" eval 'tail -2 "$SANDBOX/docker.log" | tr "\n" " " | grep -q "docker rename sqlunit-previous sqlunit docker start sqlunit" && ! grep -q "rm -f sqlunit-previous" "$SANDBOX/docker.log"'

# The pass with Docker off: "stopped" marks the server and Docker being turned off again.
update_run() { # <docker_up exit> <curl exit> <upgrade exit>
  : >"$SANDBOX/pass.log"
  (
    source "$SETUP"
    PW_FILE="$SANDBOX/pw" LOG_DIR="$SANDBOX/pass-log" log=$SANDBOX/pass.log up=$1 net=$2 result=$3
    echo pw >"$PW_FILE"
    docker_up() { return "$up"; }
    curl() { return "$net"; }
    ensure_docker() { echo started >>"$log"; }
    upgrade_sql_server() { echo upgraded >>"$log"; return "$result"; }
    server_stop() { echo stopped >>"$log"; }
    log_begin upgrade
    update_sql_server
  ) >/dev/null 2>&1
  local rc=$?
  echo "$(tr '\n' ' ' <"$SANDBOX/pass.log")rc=$rc"
}
check "with Docker off, the update starts it and turns it off again after" [ "$(update_run 1 0 0)" = "started upgraded stopped rc=0" ]
check "a failed update still turns Docker off, and fails so the next launch retries" [ "$(update_run 1 0 1)" = "started upgraded stopped rc=1" ]
check "offline, Docker isn't started and the next launch retries" [ "$(update_run 1 1 0)" = "rc=1" ]
check "with Docker already on, the update leaves it on" [ "$(update_run 0 0 0)" = "upgraded rc=0" ]

echo "Helper: restore (Docker stubbed)"
restore_run() { # <state of the database with that name, NONE, or "off" for a server that doesn't answer> [restore args...]
  : >"$SANDBOX/restore.log"
  (source "$SETUP"; HOME="$SANDBOX/rs" CONFIG_DIR="$SANDBOX/rs/.sqlserver-mac"; mkdir -p "$HOME"; add_to_path() { :; }; install_helper >/dev/null)
  echo pw >"$SANDBOX/rs/.sqlserver-mac/sa_password"; touch "$SANDBOX/rs/Class.bak"
  # The helper puts its own folders first on PATH, so docker is stubbed as an exported function.
  (docker() {
      case "$*" in
        *"SELECT state_desc FROM sys.databases"*) [ "$TAKEN" != off ] && echo "$TAKEN" ;;
        *"BACKUP DATABASE"*) echo saved >>"$RLOG"; [ -z "${NO_SPACE:-}" ] ;;
        *"SET OFFLINE"*) echo offline >>"$RLOG" ;;
        *" stat -c "*) echo 0 ;;
        *"RESTORE DATABASE"*) echo restored >>"$RLOG" ;;
      esac
    }
    export -f docker; export TAKEN=$1 RLOG="$SANDBOX/restore.log" HOME="$SANDBOX/rs"; shift
    /bin/bash "$HOME/.sqlserver-mac/bin/sqlserver" restore "$HOME/Class.bak" "$@") </dev/null 2>&1
  tr '\n' ' ' <"$SANDBOX/restore.log"
}
check "restore refuses to overwrite a database, and says how to" eval 'out=$(restore_run ONLINE); echo "$out" | grep -q "\[Class\] already exists.*--replace" && [ ! -s "$SANDBOX/restore.log" ]'
check "restore --replace saves the old database before touching it; a new name needs no flag" eval 'out=$(restore_run ONLINE --replace) && echo "$out" | grep -q "saved offline restored" && out=$(restore_run NONE Fresh) && echo "$out" | grep -q "Restored Class.bak as database \[Fresh\]"'
check "if the old database can't be saved, it isn't replaced" eval 'out=$(NO_SPACE=1 restore_run ONLINE --replace); [ "$(cat "$SANDBOX/restore.log")" = saved ]'
check "restore changes nothing when it can't check for the database" eval 'out=$(restore_run off); echo "$out" | grep -q "nothing was restored" && [ ! -s "$SANDBOX/restore.log" ]'

says() { (source "$SETUP"; readable_error "$1"); }
check "SQL Server's errors reach the app as one readable line" eval '[ "$(says "$(printf "Processed 8 pages\nMsg 911, Level 16, State 1\nDatabase X does not exist.\nMsg 3013, Level 16\nBACKUP DATABASE is terminating abnormally.")")" = "Database X does not exist." ] && says "Msg 3241, Level 16" | grep -q "isn.t a SQL Server backup" && [ "$(says "sqlserver: Nothing was restored")" = "Nothing was restored" ]'

echo "Updates"
upd="$SANDBOX/update"
mkdir -p "$upd/dmg/SQLPilot.app/Contents" "$upd/apps/SQLPilot.app/Contents"
info_plist() { printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>%s</string></dict></plist>' "$1" >"$2/Contents/Info.plist"; }
info_plist 0.99 "$upd/dmg/SQLPilot.app"
info_plist 0.1 "$upd/apps/SQLPilot.app"
hdiutil create -quiet -fs HFS+ -volname SQLPilot -srcfolder "$upd/dmg" "$upd/SQLPilot.dmg"
SQLPILOT_RELAUNCH=0 /bin/bash "$ROOT/scripts/update.sh" 999999 "$upd/apps/SQLPilot.app" 0.99 "file://$upd/SQLPilot.dmg"
check "an update not signed with SQLPilot's Developer ID is refused, old app kept" eval "grep -q '>0.1<' '$upd/apps/SQLPilot.app/Contents/Info.plist' && [ ! -e '$upd/apps/SQLPilot.app.new' ] && grep -q 'signed by SQLPilot' '$HOME/Library/Logs/SQLPilot/$(date +%F).log'"

eval "$(sed -n '/^at_least/p' "$ROOT/scripts/update.sh")"
check "version checks compare part by part" eval '! at_least 1.0 1.0.1 && at_least 1.0.1 1.0 && at_least 0.10 0.9 && ! at_least 0.9 0.10 && at_least 0.45 0.45'
mkdir -p "$upd/newer/SQLPilot.app/Contents"
info_plist 1.0 "$upd/newer/SQLPilot.app"
SQLPILOT_RELAUNCH=0 /bin/bash "$ROOT/scripts/update.sh" 999999 "$upd/newer/SQLPilot.app" 0.99 "file:///nonexistent.dmg"
check "an app already newer than the release (Homebrew moved ahead) is left alone" eval "grep -q '>1.0<' '$upd/newer/SQLPilot.app/Contents/Info.plist' && grep -q 'updated to 1.0' '$HOME/Library/Logs/SQLPilot/$(date +%F).log'"

if ((fails)); then echo "$fails unit check(s) failed."; exit 1; fi
echo "All unit checks passed."
