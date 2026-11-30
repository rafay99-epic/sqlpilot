# shellcheck shell=bash
# The SQL editor: VS Code or Cursor (a VS Code fork with the same layout under
# its own names), each with Microsoft's SQL Server extension and the saved
# "Local SQL Server" connection. Setup configures every editor that's
# installed; with none, it installs the one the student picks. There is one
# SQL Server: every editor's profile points at the same container, port and
# password, so both editors can be open at once on the same databases.
# Sourced by setup.sh; defines functions only.

EDITORS="vscode cursor"
# Where the app keeps the student's pick, shared with the sqlserver helper.
APP_DEFAULTS=com.syntaxlabtechnology.sqlpilot

editor_name() { case $1 in vscode) echo "VS Code" ;; cursor) echo "Cursor" ;; esac; }

# Prints the editor's .app path; fails when it isn't installed.
editor_app() { # <editor>
  local bundle app
  case $1 in
    vscode) bundle="Visual Studio Code.app" ;;
    cursor) bundle="Cursor.app" ;;
    *) return 1 ;;
  esac
  for app in "/Applications/$bundle" "$HOME/Applications/$bundle"; do
    if [ -d "$app" ]; then echo "$app"; return 0; fi
  done
  return 1
}

editor_cli() { # <editor> <app path>
  case $1 in vscode) echo "$2/Contents/Resources/app/bin/code" ;; cursor) echo "$2/Contents/Resources/app/bin/cursor" ;; esac
}

editor_settings() { # <editor>
  case $1 in
    vscode) echo "$HOME/Library/Application Support/Code/User/settings.json" ;;
    cursor) echo "$HOME/Library/Application Support/Cursor/User/settings.json" ;;
  esac
}

editor_extensions() { # <editor>
  case $1 in vscode) echo "$HOME/.vscode/extensions" ;; cursor) echo "$HOME/.cursor/extensions" ;; esac
}

# C# Dev Kit is licensed for VS Code only; Cursor ships its own C# extension.
editor_csharp() { # <editor>
  case $1 in vscode) echo ms-dotnettools.csdevkit ;; cursor) echo anysphere.csharp ;; esac
}

# Installed editors, space separated, VS Code first.
installed_editors() {
  local e list=""
  for e in $EDITORS; do
    if editor_app "$e" >/dev/null; then list="$list $e"; fi
  done
  echo "${list# }"
}

# The editor to install when none is: SQLSETUP_EDITOR (the app's picker), else
# ask in Terminal, else VS Code.
editor_to_install() {
  case "${SQLSETUP_EDITOR:-}" in vscode | cursor) echo "$SQLSETUP_EDITOR"; return ;; esac
  if [ -z "$UI" ] && [ -t 0 ]; then
    local a
    read -r -p "    No code editor found. Install [1] VS Code or [2] Cursor? [1] " a </dev/tty || true
    if [ "$a" = 2 ]; then echo cursor; return; fi
  fi
  echo vscode
}

# The editor to open: the app's pick if it's installed, else the first installed.
preferred_editor() {
  local pick
  pick=$(defaults read "$APP_DEFAULTS" editor 2>/dev/null) || pick=""
  if editor_app "$pick" >/dev/null; then echo "$pick"; return 0; fi
  pick=$(installed_editors)
  [ -n "$pick" ] || return 1
  echo "${pick%% *}"
}

# Adds or updates the connection in an editor's settings.json, password
# included so it connects with no prompt. Acceptable because the server only
# listens on 127.0.0.1 and the password is random. Prints "updated" or "unchanged".
add_editor_connection() { # <settings.json>
  local profile
  profile=$(printf '{"id":"sqlserver-mac-%s","groupId":"ROOT","profileName":"Local SQL Server","server":"localhost,%s","authenticationType":"SqlLogin","user":"sa","password":"%s","savePassword":true,"database":"master","encrypt":"Mandatory","trustServerCertificate":true,"containerName":"%s"}' "$NAME" "$PORT" "$PASSWORD" "$NAME")
  mkdir -p "$(dirname "$1")"
  osascript -l JavaScript "$SCRIPT_DIR/lib/editor-connection.js" "$1" "$profile"
}

# Installs the SQL Server and C# extensions, or updates them to the newest
# (--force). Leaves the saved connection alone.
install_editor_extensions() { # <editor> <app path>
  local name cli
  name=$(editor_name "$1")
  cli=$(editor_cli "$1" "$2")
  if "$cli" --install-extension ms-mssql.mssql --force >/dev/null 2>&1; then ok "$name: SQL Server extension"
  else warn "Could not install the $name SQL Server extension. Install 'SQL Server (mssql)' from the Extensions view."; fi
  if "$cli" --install-extension "$(editor_csharp "$1")" --force >/dev/null 2>&1; then ok "$name: C# extension"; fi
}

# Extensions plus the saved connection to the one SQL Server. Needs PORT and
# PASSWORD of the running setup.
setup_editor() { # <editor> <app path>
  install_editor_extensions "$1" "$2"
  if [ -n "$(add_editor_connection "$(editor_settings "$1")" 2>/dev/null)" ]; then ok "$(editor_name "$1"): saved connection \"Local SQL Server\""
  else warn "Could not add the $(editor_name "$1") connection; add it by hand with the details below."; fi
}

# The link that opens the editor connected, on the SSMS-style Object Explorer.
editor_url() { # <editor>
  echo "$1://ms-mssql.mssql/connect?server=localhost%2C$PORT&database=master&user=sa&authenticationType=SqlLogin"
}
