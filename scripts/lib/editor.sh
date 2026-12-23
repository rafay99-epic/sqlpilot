# shellcheck shell=bash
# VS Code and Cursor: SQL Server extension plus one shared "Local SQL Server"
# profile ($PROFILE, see setup.sh).

EDITORS="vscode cursor"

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

has_extension() { ls -d "$(editor_extensions "$1")/$2"-* >/dev/null 2>&1; } # <editor> <extension id>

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

# Connection details go through the environment, so the password stays out of ps.
editor_connection() { # <settings.json> [check]
  SQLPILOT_NAME=$NAME SQLPILOT_PORT=$PORT SQLPILOT_PASSWORD=$PASSWORD SQLPILOT_PROFILE=$PROFILE \
    osascript -l JavaScript "$SCRIPT_DIR/lib/editor-connection.js" "$@"
}

add_editor_connection() { # <settings.json>
  mkdir -p "$(dirname "$1")"
  editor_connection "$1"
}

# Prints current, stale, missing, or unreadable (settings.json doesn't parse).
editor_connection_state() { # <editor>
  local settings
  settings=$(editor_settings "$1")
  if ! grep -qs "sqlserver-mac-$NAME" "$settings"; then echo missing; return; fi
  editor_connection "$settings" check 2>/dev/null || echo unreadable
}

install_editor_extensions() { # <editor> <app path>
  local name cli
  name=$(editor_name "$1")
  cli=$(editor_cli "$1" "$2")
  if "$cli" --install-extension ms-mssql.mssql --force >/dev/null 2>&1; then ok "$name: SQL Server extension"
  else warn "Could not install the $name SQL Server extension. Install 'SQL Server (mssql)' from the Extensions view."; fi
  if "$cli" --install-extension "$(editor_csharp "$1")" --force >/dev/null 2>&1; then ok "$name: C# extension"
  else warn "Could not install the $name C# extension. Install it from the Extensions view."; fi
}

setup_editor() { # <editor> <app path>
  install_editor_extensions "$1" "$2"
  if [ -n "$(add_editor_connection "$(editor_settings "$1")" 2>/dev/null)" ]; then ok "$(editor_name "$1"): saved connection \"$PROFILE\""
  else warn "Could not add the $(editor_name "$1") connection; add it by hand with the details below."; fi
}
