# shellcheck shell=bash
# The `sqlserver` command and dotnet-ef, for students who use Terminal.
# Sourced by setup.sh; defines functions only.

# Installs scripts/sqlserver to ~/.sqlserver-mac/bin and puts it on PATH. Dev
# gets sqlserver-dev in ~/.sqlserver-mac-dev/bin, so the two never shadow.
install_helper() {
  mkdir -p "$CONFIG_DIR/bin"
  render_helper >"$CONFIG_DIR/bin/$HELPER"
  chmod +x "$CONFIG_DIR/bin/$HELPER"
  add_to_path ".sqlserver-mac$SUFFIX/bin"
  ok "$HELPER helper (type: $HELPER)"
}

render_helper() {
  sed -e "s/__NAME__/$NAME/" -e "s/__SUFFIX__/$SUFFIX/" -e "s/__DEFAULTS__/$APP_DEFAULTS/" \
    -e "s/__APP__/$APP_NAME/" "$SCRIPT_DIR/sqlserver"
}

dotnet_ef_version() { dotnet tool list --global | awk '$1 == "dotnet-ef" {print $2}'; } # empty when not installed

# Installs the EF Core CLI, or updates it to the newest release for the
# installed .NET SDK's major version.
install_dotnet_ef() {
  if ! command -v dotnet >/dev/null; then warn ".NET SDK not installed."; return 0; fi
  local verb=install version major
  major=$(dotnet --version | cut -d. -f1)
  version=$(dotnet_ef_version)
  if [ -n "$version" ]; then verb=update; fi
  # Asking for an older one than the student has fails, and theirs works.
  if [ "${version%%.*}" -gt "$major" ] 2>/dev/null; then
    ok "dotnet-ef $version"
  elif dotnet tool "$verb" --global dotnet-ef --version "$major.*" >/dev/null 2>&1; then
    ok "dotnet-ef $(dotnet_ef_version)"
  else
    warn "Could not $verb dotnet-ef. Try: dotnet tool $verb --global dotnet-ef"
  fi
  # ~/.dotnet/tools must be on PATH for `dotnet ef` in new shells.
  add_to_path '.dotnet/tools'
}

# Appends $HOME/<dir> to PATH in ~/.zprofile unless a profile already has it.
add_to_path() { # <dir relative to $HOME>
  if ! grep -qs "$1" "$HOME/.zprofile" "$HOME/.zshrc"; then
    printf '\nexport PATH="$PATH:$HOME/%s"\n' "$1" >>"$HOME/.zprofile"
  fi
}
