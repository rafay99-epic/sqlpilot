# shellcheck shell=bash
# The app's Databases tab: list, backup, restore, scripts and the sample.
# The `sqlserver` helper does the work, so the app and Terminal behave the same.
# Sourced by setup.sh; defines functions only.

SAMPLE_DB=AdventureWorks2022
SAMPLE_URL="https://github.com/Microsoft/sql-server-samples/releases/download/adventureworks/$SAMPLE_DB.bak"

# One "database|MB|last backup (unix seconds)|state|name" line each, without
# SQL Server's own. The name is last because it may contain a "|". A backup from
# before the database was created or last restored is of something else.
list_databases() {
  PASSWORD=$(saved_password) || die "The database isn't set up yet."
  sql "SELECT CONCAT('database|',
      (SELECT SUM(CAST(size AS bigint)) / 128 FROM sys.master_files f WHERE f.database_id = d.database_id), '|',
      (SELECT DATEDIFF_BIG(second, '1970-01-01', MAX(b.backup_finish_date)) - DATEDIFF(second, GETUTCDATE(), GETDATE())
        FROM msdb.dbo.backupset b WHERE b.database_name = d.name AND b.type = 'D' AND b.backup_finish_date >= d.create_date
          AND b.backup_finish_date >= ISNULL((SELECT MAX(r.restore_date) FROM msdb.dbo.restorehistory r WHERE r.destination_database_name = d.name), d.create_date)), '|',
      d.state_desc COLLATE DATABASE_DEFAULT, '|', d.name)
    FROM sys.databases d WHERE d.database_id > 4 ORDER BY d.name"
}

# Runs one `sqlserver` command and reports a failure as one readable line.
helper_job() { # <sqlserver args...>
  local out rc=0
  out=$(bash -c "$(render_helper)" "$HELPER" "$@" 2>&1) || rc=$?
  ((rc)) || return 0
  printf '%s\n' "$out" | tail -20 | while IFS= read -r line; do log_line "  $line"; done
  die "$(readable_error "$out")"
}

# SQL Server prints "Msg <number>, Level…" and the reason on the next line.
readable_error() { # <output>
  local number reason
  number=$(printf '%s\n' "$1" | sed -n 's/^Msg \([0-9]*\),.*/\1/p' | head -1)
  case $number in
    3241 | 3254 | 3203 | 3183 | 3189 | 3242 | 3243) echo "This file isn't a SQL Server backup, or it's damaged. Download it again."; return ;;
    3169) echo "This backup was made by a newer SQL Server than 2022, so it can't be opened here."; return ;;
  esac
  reason=$(printf '%s\n' "$1" | awk '/^Msg [0-9]+,/ { getline; print; exit }')
  [ -n "$reason" ] || reason=$(printf '%s\n' "$1" | grep -v '^[[:space:]]*$' | tail -1)
  printf '%s\n' "${reason#"$HELPER: "}"
}

add_sample() {
  SAMPLE_TMP=$(mktemp -d) # removed in on_exit
  say "Downloading $SAMPLE_DB (200 MB)…"
  curl -fsSL --retry 3 --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$SAMPLE_TMP/sample.bak" "$SAMPLE_URL" \
    || die "Couldn't download $SAMPLE_DB. Check your internet connection and try again."
  say "Restoring $SAMPLE_DB…"
  helper_job restore "$SAMPLE_TMP/sample.bak" "$SAMPLE_DB"
}
