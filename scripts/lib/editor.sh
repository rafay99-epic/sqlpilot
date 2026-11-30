# shellcheck shell=bash
# VS Code and Cursor: SQL Server extension plus one shared "Local SQL Server" profile.

EDITORS="vscode cursor"
APP_DEFAULTS=com.syntaxlabtechnology.sqlpilot

editor_name() { case $1 in vscode) echo "VS Code" ;; cursor) echo "Cursor" ;; esac; }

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

editor_csharp() { # <editor>
  case $1 in vscode) echo ms-dotnettools.csdevkit ;; cursor) echo anysphere.csharp ;; esac
}

installed_editors() {
  local e list=""
  for e in $EDITORS; do
    if editor_app "$e" >/dev/null; then list="$list $e"; fi
  done
  echo "${list# }"
}

editor_to_install() {
  case "${SQLSETUP_EDITOR:-}" in vscode | cursor) echo "$SQLSETUP_EDITOR"; return ;; esac
  if [ -z "$UI" ] && [ -t 0 ]; then
    local a
    read -r -p "    No code editor found. Install [1] VS Code or [2] Cursor? [1] " a </dev/tty || true
    if [ "$a" = 2 ]; then echo cursor; return; fi
  fi
  echo vscode
}

preferred_editor() {
  local pick
  pick=$(defaults read "$APP_DEFAULTS" editor 2>/dev/null) || pick=""
  if editor_app "$pick" >/dev/null; then echo "$pick"; return 0; fi
  pick=$(installed_editors)
  [ -n "$pick" ] || return 1
  echo "${pick%% *}"
}

connection_profile() {
  local pw=${PASSWORD//\\/\\\\}
  pw=${pw//\"/\\\"}
  pw=${pw//$'\t'/\\t}
  pw=${pw//$'\n'/\\n}
  pw=${pw//$'\r'/\\r}
  printf '{"id":"sqlserver-mac-%s","groupId":"ROOT","profileName":"Local SQL Server","server":"localhost,%s","authenticationType":"SqlLogin","user":"sa","password":"%s","savePassword":true,"database":"master","encrypt":"Mandatory","trustServerCertificate":true,"containerName":"%s"}' "$NAME" "$PORT" "$pw" "$NAME"
}

add_editor_connection() { # <settings.json>
  mkdir -p "$(dirname "$1")"
  osascript -l JavaScript "$SCRIPT_DIR/lib/editor-connection.js" "$1" "$(connection_profile)"
}

editor_connection_state() { # <editor>
  local settings
  settings=$(editor_settings "$1")
  if ! grep -qs "sqlserver-mac-$NAME" "$settings"; then echo missing; return; fi
  osascript -l JavaScript "$SCRIPT_DIR/lib/editor-connection.js" "$settings" "$(connection_profile)" check 2>/dev/null || echo stale
}

install_editor_extensions() { # <editor> <app path>
  local name cli
  name=$(editor_name "$1")
  cli=$(editor_cli "$1" "$2")
  if "$cli" --install-extension ms-mssql.mssql --force >/dev/null 2>&1; then ok "$name: SQL Server extension"
  else warn "Could not install the $name SQL Server extension. Install 'SQL Server (mssql)' from the Extensions view."; fi
  if "$cli" --install-extension "$(editor_csharp "$1")" --force >/dev/null 2>&1; then ok "$name: C# extension"; fi
}

setup_editor() { # <editor> <app path>
  install_editor_extensions "$1" "$2"
  if [ -n "$(add_editor_connection "$(editor_settings "$1")" 2>/dev/null)" ]; then ok "$(editor_name "$1"): saved connection \"Local SQL Server\""
  else warn "Could not add the $(editor_name "$1") connection; add it by hand with the details below."; fi
}
