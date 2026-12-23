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

# An uninstalled extension keeps its folder, listed in .obsolete, until the editor restarts.
has_extension() { # <editor> <extension id>
  local dir root
  root=$(editor_extensions "$1")
  for dir in "$root/$2"-*/; do
    [ -d "$dir" ] || continue
    dir=${dir%/}
    grep -qsF "\"${dir##*/}\":true" "$root/.obsolete" || return 0
  done
  return 1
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

# Store downloads fail now and then, so it tries twice. The log gets the reason.
# Never updates one that's there: an editor that is open during the update can't
# open the connect link until it restarts. Editors update extensions themselves.
add_extension() { # <editor> <editor cli> <extension id>
  local out try
  if has_extension "$1" "$3"; then return 0; fi
  shift
  for try in 1 2; do
    out=$("$1" --install-extension "$2" --force 2>&1) && return 0
    log_line "$2, try $try: $(printf '%s' "$out" | tail -3 | tr '\n' ' ')"
  done
  return 1
}

install_editor_extensions() { # <editor> <app path>
  local name cli
  name=$(editor_name "$1")
  cli=$(editor_cli "$1" "$2")
  if add_extension "$1" "$cli" ms-mssql.mssql; then ok "$name: SQL Server extension"
  else warn "Could not install the $name SQL Server extension. Install 'SQL Server (mssql)' from the Extensions view."; fi
  if add_extension "$1" "$cli" "$(editor_csharp "$1")"; then ok "$name: C# extension"
  else warn "Could not install the $name C# extension. Install it from the Extensions view."; fi
}

# The SQL extension connects through a database service that must match the Mac.
# VS Code's store ships one. Cursor's ships only the Linux build, so without this
# the first connection, and the first after every extension update, stops to
# download it (two 90 MB downloads in a row). The extension prefers an OSX folder
# when there is one. If this fails, the extension still downloads it itself.
install_editor_service() { # <editor>
  local dir version arch=x64 tmp ready=0
  dir=$(ls -td "$(editor_extensions "$1")"/ms-mssql.mssql-*/sqltoolsservice/*/ 2>/dev/null | head -1) || dir=""
  dir=${dir%/} version=${dir##*/}
  case $version in "" | *[!0-9.]*) return 0 ;; esac
  if [ -x "$dir/OSX/MicrosoftSqlToolsServiceLayer" ]; then return 0; fi
  # The Portable build works too, but only with the .NET runtime extension.
  if [ -f "$dir/Portable/MicrosoftSqlToolsServiceLayer.dll" ] && has_extension "$1" ms-dotnettools.vscode-dotnet-runtime; then return 0; fi
  if [ "$(uname -m)" = arm64 ]; then arch=arm64; fi
  say "$(editor_name "$1"): downloading the database service it connects with (90 MB)"
  tmp=$(mktemp -d "$dir/.sqlpilot-XXXXXX") || return 0
  if curl -fsSL --retry 3 --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$tmp/service.tar.gz" \
      "https://github.com/microsoft/sqltoolsservice/releases/download/$version/microsoft.sqltools.servicelayer-osx-$arch-net10.0.tar.gz" \
    && mkdir "$tmp/OSX" && tar -xzf "$tmp/service.tar.gz" -C "$tmp/OSX" && [ -x "$tmp/OSX/MicrosoftSqlToolsServiceLayer" ]; then
    # Moved in whole, so the extension never sees half of it.
    if [ -e "$dir/OSX" ] || mv "$tmp/OSX" "$dir/OSX"; then ready=1; fi
  fi
  # Before any output: if the app has quit, printing ends this script.
  rm -rf "$tmp"
  if ((ready)); then ok "$(editor_name "$1"): ready to connect"
  else warn "$(editor_name "$1"): couldn't download the database service, so its first connection will be slow"; fi
}

# setup.sh editors: the app runs this in the background, so it takes no lock.
prepare_editors() {
  local editor
  for editor in $(installed_editors); do install_editor_service "$editor"; done
}

setup_editor() { # <editor> <app path>
  install_editor_extensions "$1" "$2"
  install_editor_service "$1"
  if [ -n "$(add_editor_connection "$(editor_settings "$1")" 2>/dev/null)" ]; then ok "$(editor_name "$1"): saved connection \"$PROFILE\""
  else warn "Could not add the $(editor_name "$1") connection; add it by hand with the details below."; fi
}
