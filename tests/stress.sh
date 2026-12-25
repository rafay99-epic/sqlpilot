#!/bin/bash
# Stress test for setup.sh. Runs in a sandbox (temp HOME, container
# "sqlstress" on port 14339), so the real "sqlserver" container and
# ~/.sqlserver-mac are never touched. Needs Docker running.
#
#   ./tests/stress.sh                    # everything, 90 s load phase
#   STRESS_SECONDS=300 ./tests/stress.sh # longer soak
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SETUP="$ROOT/scripts/setup.sh"
NAME=sqlstress
PORT=14339
SECS=${STRESS_SECONDS:-90}
SQLCMD=/opt/mssql-tools18/bin/sqlcmd
SANDBOX=$(mktemp -d)
LOGS="$SANDBOX/logs"
mkdir -p "$SANDBOX/home" "$LOGS"
# Pin the engine before HOME changes, since docker reads its context from HOME.
DOCKER_HOST=$(docker context inspect --format '{{.Endpoints.docker.Host}}') || exit 1
export DOCKER_HOST
CLIPBOARD=$(pbpaste)
fails=0

cleanup() {
  docker rm -f "$NAME" "${NAME}2" "$NAME-other" >/dev/null 2>&1
  docker volume rm "$NAME-data" "${NAME}2-data" >/dev/null 2>&1
  printf '%s' "$CLIPBOARD" | pbcopy
  rm -rf "$SANDBOX"
}
trap cleanup EXIT

pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fails=$((fails + 1)); }
check() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }

# setup <log name> [VAR=value...]: runs setup.sh in the sandbox, returns its exit code
setup() {
  local log=$1; shift
  env HOME="$SANDBOX/home" MSSQL_CONTAINER="$NAME" MSSQL_PORT="$PORT" SQLSETUP_SKIP_APPS=1 "$@" \
    /bin/bash "$SETUP" </dev/null >"$LOGS/$log" 2>&1
}
logged() { grep -q "$2" "$LOGS/$1"; }
limits_are() { # <MB> <cpus>
  [ "$(docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.NanoCpus}}' "$NAME")" = "$(($1 * 1048576)) $(($2 * 1000000000))" ]
}
sql() {
  docker exec -e SQLCMDPASSWORD="$(cat "$SANDBOX/home/.sqlserver-mac/sa_password")" "$NAME" \
    "$SQLCMD" -C -S localhost -U sa -b -h -1 -W -Q "SET NOCOUNT ON; $1"
}

"$ROOT/tests/unit.sh" || fails=$((fails + 1))

echo "Install scenarios"
t0=$(now)
setup fresh MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2
check "fresh install on 8 GB tier" [ $? = 0 ]
echo "    took $(printf '%.0f' "$(echo "$(now) - $t0" | bc)")s (includes image pull if not cached)"
check "container limited to 2560 MB, 2 CPUs" limits_are 2560 2
cap=$(sql 'SELECT physical_memory_kb / 1024 FROM sys.dm_os_sys_info' | head -1)
check "SQL Server caps itself inside the container (${cap} MB of 2560)" [ "${cap:-0}" -le 2560 ]

t0=$(now)
setup rerun MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2
rc=$?; dt=$(echo "$(now) - $t0" | bc)
check "re-run is a no-op (${dt}s)" eval "[ $rc = 0 ] && logged rerun 'Already running'"

docker stop "$NAME" >/dev/null
setup stopped MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2
rc=$?; check "re-run starts a stopped container" eval "[ $rc = 0 ] && logged stopped 'Container started'"

setup resize MSSQL_MEMORY_MB=3072 MSSQL_CPUS=3
rc=$?; check "changed limits are applied on re-run" eval "[ $rc = 0 ] && limits_are 3072 3"
setup resize-back MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2

setup concurrent-a MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2 & a=$!
setup concurrent-b MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2 & b=$!
wait $a; ra=$?; wait $b; rb=$?
busy=$(grep -l "already running in another window" "$LOGS"/concurrent-* | wc -l | tr -d ' ')
check "double launch: one runs, one stops cleanly (exit $ra/$rb)" eval "[ $((ra + rb)) -le 1 ] && [ $busy -le 1 ]"

mkdir -p "$SANDBOX/home/.sqlserver-mac/.lock" && echo 999999 >"$SANDBOX/home/.sqlserver-mac/.lock/pid"
setup stale-lock MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2
check "stale lock from a killed run is ignored" [ $? = 0 ]

setup port-taken MSSQL_CONTAINER="${NAME}2"
rc=$?; check "busy port fails with a clear message" eval "[ $rc != 0 ] && logged port-taken 'already in use'"

mv "$SANDBOX/home/.sqlserver-mac/sa_password" "$SANDBOX/pw"
setup no-pw MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2
rc=$?; check "a deleted password file is recovered from the container" eval "[ $rc = 0 ] && cmp -s '$SANDBOX/pw' '$SANDBOX/home/.sqlserver-mac/sa_password'"

setup too-small MSSQL_MEMORY_MB=1024
rc=$?; check "memory below SQL Server's floor is rejected" eval "[ $rc != 0 ] && logged too-small 'at least 2560'"

check "server only reachable from this Mac (127.0.0.1)" eval '[ "$(docker port "$NAME" 1433/tcp)" = "127.0.0.1:$PORT" ]'

echo "App commands: status / start / stop"
app() { env HOME="$SANDBOX/home" MSSQL_CONTAINER="$NAME" MSSQL_PORT="$PORT" SQLSETUP_UI=1 /bin/bash "$SETUP" "$@" </dev/null 2>&1; }
state_of() { app status | sed -n 's/^state|//p'; }
check "status says on when the database is running" [ "$(state_of)" = on ]
check "status lists every part" eval '[ "$(app status | grep -c "^check|")" -ge 9 ]'
docker update --restart unless-stopped "$NAME" >/dev/null # as SQLPilot 0.4 made it
# Another container keeps Stop from quitting the Docker these tests run on.
docker run -d --rm --name "$NAME-other" --platform linux/amd64 --entrypoint sleep mcr.microsoft.com/mssql/server:2022-latest 3600 >/dev/null
t0=$(now); app stop >"$LOGS/app-stop"; dt=$(echo "$(now) - $t0" | bc)
check "stop is SQL Server's own clean shutdown, not a kill after a timeout (${dt}s)" eval '[ "$(docker inspect -f "{{.State.ExitCode}}" "$NAME")" != 137 ] && [ "$(echo "$dt < 20" | bc)" = 1 ]'
check "stop leaves Docker on for another running container" eval 'docker info >/dev/null 2>&1'
check "stop turns it off" eval '[ "$(state_of)" = off ] && [ "$(docker inspect -f "{{.State.Running}}" "$NAME")" = false ]'
t0=$(now); app start >"$LOGS/app-start"; rc=$?; dt=$(echo "$(now) - $t0" | bc)
check "start turns it back on (${dt}s)" eval "[ $rc = 0 ] && [ \"\$(state_of)\" = on ]"
docker update --restart unless-stopped "$NAME" >/dev/null
setup old-policy MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2
check "Repair stops an older container from starting with Docker" [ "$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$NAME")" = no ]
setup ui-run MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2 SQLSETUP_UI=1
check "app-mode setup reports step 6 of 6 and never prints the password" eval "grep -q '^progress|6|6|' '$LOGS/ui-run' && ! grep -q 'Dev-' '$LOGS/ui-run'"

echo "Helper: sqlserver run / restore"
helper() { HOME="$SANDBOX/home" "$SANDBOX/home/.sqlserver-mac/bin/sqlserver" "$@"; }
printf 'CREATE DATABASE ClassDb;\nGO\nUSE ClassDb;\nCREATE TABLE Students (Id int PRIMARY KEY, Name nvarchar(50));\nINSERT Students VALUES (1, N%sAda%s), (2, N%sGrace%s);\nGO\n' "'" "'" "'" "'" >"$SANDBOX/class.sql"
helper run "$SANDBOX/class.sql" >"$LOGS/helper-run" 2>&1
check "sqlserver run executes a professor's .sql file" [ "$(sql 'SELECT COUNT(*) FROM ClassDb.dbo.Students' | head -1)" = 2 ]
sql "BACKUP DATABASE ClassDb TO DISK = N'/var/opt/mssql/data/ClassDb.bak' WITH INIT" >/dev/null
docker cp "$NAME:/var/opt/mssql/data/ClassDb.bak" "$SANDBOX/ClassDb.bak" >/dev/null
helper restore "$SANDBOX/ClassDb.bak" "Restored O'Brien" >"$LOGS/helper-restore" 2>&1
check "sqlserver restore loads a .bak under a new name (quotes too)" eval "[ \"\$(sql \"SELECT COUNT(*) FROM [Restored O'Brien].dbo.Students\" | head -1)\" = 2 ]"
students() { sql 'SELECT COUNT(*) FROM ClassDb.dbo.Students' | head -1; }
sql "INSERT ClassDb.dbo.Students VALUES (3, N'Edsger')" >/dev/null
helper restore "$SANDBOX/ClassDb.bak" </dev/null >"$LOGS/helper-restore2" 2>&1; rc=$?
check "sqlserver restore leaves an existing database alone, and says so" eval "[ $rc != 0 ] && logged helper-restore2 'already exists' && [ \"\$(students)\" = 3 ]"
helper restore "$SANDBOX/ClassDb.bak" --replace </dev/null >"$LOGS/helper-restore3" 2>&1; rc=$?
check "sqlserver restore --replace replaces it" eval "[ $rc = 0 ] && [ \"\$(students)\" = 2 ]"

echo "Databases tab: list, backup, restore, scripts"
listed() { app databases | grep -F "|$1"; }
class_backup="$SANDBOX/my backups/Class Db.bak"; mkdir -p "$SANDBOX/my backups"
check "databases lists the student's own, with no backup yet" eval 'listed "ONLINE|ClassDb" | grep -qE "^database\|[0-9]+\|\|ONLINE\|ClassDb$" && [ -z "$(listed "|master")" ]'
app backup ClassDb "$class_backup" >"$LOGS/backup"; rc=$?
backed_up=$(listed "ONLINE|ClassDb" | cut -d'|' -f3)
check "a backup is saved where the student picked, and the list knows when" eval '[ $rc = 0 ] && [ -s "$class_backup" ] && [ "$(($(date +%s) - ${backed_up:-0}))" -lt 120 ]'
app backup ClassDb "$class_backup" >"$LOGS/backup2"; rc=$?
check "a backup never overwrites a file unless told to" eval '[ $rc != 0 ] && logged backup2 "already exists"'
app backup NoSuchDb "$SANDBOX/none.bak" >"$LOGS/backup3"; rc=$?
check "a failed backup says why and leaves no file" eval '[ $rc != 0 ] && logged backup3 "^error|.*NoSuchDb.* does not exist" && [ ! -e "$SANDBOX/none.bak" ]'

sql "INSERT ClassDb.dbo.Students VALUES (9, N'Newer')" >/dev/null
docker exec -e SQLCMDPASSWORD="$(cat "$SANDBOX/home/.sqlserver-mac/sa_password")" "$NAME" "$SQLCMD" -C -S localhost -U sa -d ClassDb -Q "WAITFOR DELAY '00:02'" >/dev/null 2>&1 &
editor=$!; sleep 2 # an editor connected to the database
app restore "$class_backup" ClassDb --replace >"$LOGS/replace"; rc=$?
kill "$editor" 2>/dev/null; wait "$editor" 2>/dev/null
old=$(ls "$SANDBOX/home/SQLPilot Backups/"ClassDb*.bak 2>/dev/null | tail -1)
check "after a replace, the old contents' backup doesn't count as the new one's" eval 'listed "ONLINE|ClassDb" | grep -qE "^database\|[0-9]+\|\|"'
check "replace works while an editor is connected" eval '[ $rc = 0 ] && [ "$(sql "SELECT COUNT(*) FROM ClassDb.dbo.Students WHERE Id = 9" | head -1)" = 0 ]'
app restore "$old" OldClass >"$LOGS/undo"
check "the replaced database was saved first and can be brought back" [ "$(sql "SELECT COUNT(*) FROM OldClass.dbo.Students WHERE Id = 9" | head -1)" = 1 ]

students_now() { sql "SELECT CONCAT(COUNT(*), ' ', (SELECT state_desc FROM sys.databases WHERE name = 'OldClass')) FROM OldClass.dbo.Students" | head -1; }
before=$(students_now)
echo "not a backup" >"$SANDBOX/junk.bak"
app restore "$SANDBOX/junk.bak" OldClass --replace >"$LOGS/junk"; rc=$?
check "a file that isn't a backup is refused in plain words, database untouched" eval '[ $rc != 0 ] && logged junk "^error|This file isn.t a SQL Server backup" && [ "$(students_now)" = "$before" ]'
head -c 300000 "$class_backup" >"$SANDBOX/half.bak"
app restore "$SANDBOX/half.bak" OldClass --replace >"$LOGS/half"; rc=$?
check "half a download is refused, database untouched" eval '[ $rc != 0 ] && logged half "^error|" && [ "$(students_now)" = "$before" ]'
sql "CREATE DATABASE Blocker ON (NAME = b, FILENAME = '/var/opt/mssql/data/OldClass_Taken.mdf'); CREATE DATABASE Src ON (NAME = Taken, FILENAME = '/var/opt/mssql/data/src.mdf')" >/dev/null
app backup Src "$SANDBOX/src.bak" >/dev/null
app restore "$SANDBOX/src.bak" OldClass --replace >"$LOGS/late"; rc=$?
check "a restore that fails late brings the old database back online" eval '[ $rc != 0 ] && [ "$(students_now)" = "$before" ]'

printf "CREATE TABLE \"Names\" (N nvarchar(20));\r\nGO\r\nINSERT Names VALUES (N'Zo\xc3\xab');\r\nGO\r\n" >"$SANDBOX/utf8.sql"
{ printf '\xff\xfe'; iconv -f UTF-8 -t UTF-16LE "$SANDBOX/utf8.sql"; } >"$SANDBOX/ssms.sql"
app run "$SANDBOX/ssms.sql" Week3 --new >"$LOGS/ssms"; rc=$?
check "a script saved by SSMS (UTF-16) runs in a new database, accents kept" eval '[ $rc = 0 ] && [ "$(sql "SELECT COUNT(*) FROM Week3.dbo.Names WHERE N = N'"'Zo'"' + NCHAR(235)" | head -1)" = 1 ]'
app run "$SANDBOX/ssms.sql" Week3 >"$LOGS/ssms2"; rc=$?
check "a script's error reaches the app" eval '[ $rc != 0 ] && logged ssms2 "^error|There is already an object named .Names."'
odd="We]ird | O'Db Café"
app run "$SANDBOX/ssms.sql" "$odd" --new >"$LOGS/odd"; app backup "$odd" "$SANDBOX/odd.bak" >>"$LOGS/odd"; app restore "$SANDBOX/odd.bak" "$odd" --replace >>"$LOGS/odd"; rc=$?
check "names with brackets, pipes, quotes and accents survive backup, restore and the list" eval '[ $rc = 0 ] && [ -n "$(listed "ONLINE|$odd")" ]'
check "no backup files pile up inside the container" [ -z "$(docker exec "$NAME" ls /var/opt/mssql/backup)" ]
check "the password never reaches the app or the log" eval '! grep -rqF "$(cat "$SANDBOX/home/.sqlserver-mac/sa_password")" "$LOGS/replace" "$LOGS/odd" "$SANDBOX/home/Library/Logs"'

echo "Upgrade: newer SQL Server image, databases kept"
# A local child of the official image has a different ID, so upgrade sees "newer" with no download.
printf 'FROM mcr.microsoft.com/mssql/server:2022-latest\nLABEL sqlpilot.stress=older\n' \
  | docker build -q --platform linux/amd64 -t sqlstress-older - >/dev/null
docker rm -f "$NAME" >/dev/null
docker run -d --name "$NAME" --platform linux/amd64 -e ACCEPT_EULA=Y -e MSSQL_PID=Developer \
  -e MSSQL_SA_PASSWORD="$(cat "$SANDBOX/home/.sqlserver-mac/sa_password")" -p "127.0.0.1:$PORT:1433" \
  -v "$NAME-data:/var/opt/mssql" --memory 2560m --memory-swap 2560m --cpus 2 --restart unless-stopped sqlstress-older >/dev/null
for ((i = 0; i < 90; i++)); do sql 'SELECT 1' >/dev/null 2>&1 && break; sleep 2; done
SQLSETUP_SKIP_APPS=1 app upgrade >"$LOGS/upgrade"; rc=$?
check "upgrade moves the server onto the newer image" eval "[ $rc = 0 ] && grep -q 'SQL Server updated' '$LOGS/upgrade' && [ \"\$(docker inspect -f '{{.Image}}' '$NAME')\" = \"\$(docker image inspect -f '{{.Id}}' mcr.microsoft.com/mssql/server:2022-latest)\" ]"
check "upgrade keeps databases, port, limits and the running state" eval "[ \"\$(sql 'SELECT COUNT(*) FROM ClassDb.dbo.Students' | head -1)\" = 2 ] && limits_are 2560 2 && [ \"\$(docker port '$NAME' 1433/tcp)\" = '127.0.0.1:$PORT' ] && [ \"\$(state_of)\" = on ] && ! docker inspect '$NAME-previous' >/dev/null 2>&1"
SQLSETUP_SKIP_APPS=1 app upgrade >"$LOGS/upgrade2"
check "a second upgrade finds nothing newer" grep -q 'SQL Server is up to date' "$LOGS/upgrade2"
docker image rm sqlstress-older >/dev/null 2>&1

echo "Load: 8 sessions for ${SECS}s on 2560 MB / 2 CPUs"
sql "CREATE DATABASE StressDb; ALTER DATABASE StressDb SET RECOVERY SIMPLE; ALTER DATABASE StressDb SET READ_COMMITTED_SNAPSHOT ON;" >/dev/null
t0=$(now)
sql "USE StressDb;
  CREATE TABLE t (id int IDENTITY PRIMARY KEY, k int NOT NULL, g uniqueidentifier NOT NULL DEFAULT NEWID(), pad char(1000) NOT NULL DEFAULT 'x');
  INSERT t (k) SELECT TOP (1000000) ABS(CHECKSUM(NEWID())) % 10000 FROM sys.all_objects a CROSS JOIN sys.all_objects b;" >/dev/null
check "loaded 1M rows (~1 GB) in $(printf '%.0f' "$(echo "$(now) - $t0" | bc)")s" [ "$(sql 'SELECT COUNT(*) FROM StressDb.dbo.t' | head -1)" = 1000000 ]

work="USE StressDb;
  DECLARE @end datetime2 = DATEADD(second, $SECS, SYSDATETIME()), @x bigint;
  WHILE SYSDATETIME() < @end BEGIN
    BEGIN TRY
    SELECT @x = COUNT(*) FROM (SELECT TOP 200000 * FROM t ORDER BY g) s;
    SELECT @x = COUNT(*) FROM (SELECT k, COUNT(*) c, MAX(pad) p FROM t GROUP BY k) s;
    SELECT @x = COUNT(*) FROM t a JOIN t b ON a.k = b.k WHERE a.id % 97 = 0 AND b.id % 89 = 0;
    UPDATE TOP (5000) t SET g = NEWID() WHERE id % 50 = ABS(CHECKSUM(NEWID())) % 50;
    END TRY
    BEGIN CATCH
      -- Deadlock victims retry, like an app would. Anything else fails the worker.
      IF ERROR_NUMBER() <> 1205 THROW;
      PRINT 'deadlock';
    END CATCH
  END"
pids=()
for n in 1 2 3 4 5 6 7 8; do
  sql "$work" >"$LOGS/worker-$n" 2>&1 & pids+=($!)
done

peak_mb=0 max_lat=0 min_free=100 samples=0
end=$(($(date +%s) + SECS))
while (($(date +%s) < end)); do
  mem=$(docker stats --no-stream --format '{{.MemUsage}}' "$NAME" | awk '{v=$1; u=v; gsub(/[0-9.]/,"",u); gsub(/[A-Za-z]/,"",v); print (u=="GiB") ? int(v*1024) : int(v)}')
  ((mem > peak_mb)) && peak_mb=$mem
  t0=$(now); sql 'SELECT 1' >/dev/null; lat=$(echo "$(now) - $t0" | bc)
  (($(echo "$lat > $max_lat" | bc))) && max_lat=$lat
  free=$(memory_pressure -Q 2>/dev/null | awk -F': ' '/percentage/{gsub(/%/,"",$2); print $2}')
  ((${free:-100} < min_free)) && min_free=$free
  samples=$((samples + 1))
done
worker_fail=0
for p in "${pids[@]}"; do wait "$p" || worker_fail=$((worker_fail + 1)); done

echo "    samples=$samples peak container RAM=${peak_mb} MB, slowest SELECT 1=${max_lat}s, lowest host free memory=${min_free}%"
deadlocks=$(cat "$LOGS"/worker-* | grep -c deadlock)
echo "    deadlocks retried: $deadlocks"
check "all 8 workers finished without errors ($worker_fail failed)" [ $worker_fail = 0 ]
check "container RAM stayed under its 2560 MB cap" [ "$peak_mb" -le 2560 ]
check "not OOM-killed, no restarts" [ "$(docker inspect -f '{{.State.OOMKilled}} {{.RestartCount}} {{.State.Running}}' "$NAME")" = "false 0 true" ]
check "stayed responsive under load (slowest SELECT 1 under 5s)" [ "$(echo "$max_lat < 5" | bc)" = 1 ]
check "still accepting queries after load" [ "$(sql 'SELECT 1' | head -1)" = 1 ]

echo "Repair"
docker rm -f "$NAME" >/dev/null
check "status says broken when the database was deleted" eval '[ "$(state_of)" = broken ] && [ "$(app status | sed -n "s/^reason|//p")" = "The database was removed." ]'
setup repair MSSQL_MEMORY_MB=2560 MSSQL_CPUS=2 SQLSETUP_UI=1
check "Fix it (setup) brings it back" eval '[ "$(state_of)" = on ]'

if ((fails)); then
  kept=$(mktemp -d /tmp/sqlstress-logs.XXXX)
  cp -R "$LOGS/." "$kept/"
  echo "$fails check(s) failed. Logs: $kept"
  exit 1
fi
echo "All checks passed."
