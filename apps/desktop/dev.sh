#!/bin/bash
# Builds the current branch as SQLPilot Dev: a Debug build, ad-hoc signed (no
# Developer ID needed), with the red ember icon. It runs next to the real
# SQLPilot with its own SQL Server (container sqlserver-dev, port 14333),
# password, logs and editor profile, and never updates. Break it all you like.
#   apps/desktop/dev.sh          # build and open SQLPilot Dev
#   apps/desktop/dev.sh test     # run the unit tests
set -euo pipefail
cd "$(dirname "$0")"

[ -f build/AppIcon-dev.icns ] || ../../assets/make-icon.sh ember build/AppIcon-dev.icns
cp build/AppIcon-dev.icns build/AppIcon.icns
xcodegen generate --quiet --spec project.yml
VERSION="0.$(git rev-list --count HEAD 2>/dev/null || echo 0)"
sign=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= OTHER_CODE_SIGN_FLAGS= MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$VERSION")

if [ "${1:-run}" = test ]; then
  xcodebuild -quiet -project SQLPilot.xcodeproj -scheme SQLPilot -destination 'platform=macOS' \
    -derivedDataPath build/dd "${sign[@]}" test
  echo "Tests passed."
else
  xcodebuild -quiet -project SQLPilot.xcodeproj -scheme SQLPilot -destination 'platform=macOS' \
    -configuration Debug -derivedDataPath build/dd "${sign[@]}" build
  osascript -e 'tell application id "com.syntaxlabtechnology.sqlpilot.dev" to quit' 2>/dev/null || true
  open "build/dd/Build/Products/Debug/SQLPilot.app"
  echo "Opened SQLPilot Dev $VERSION, branch $(git rev-parse --abbrev-ref HEAD) @ $(git rev-parse --short HEAD)"
fi
