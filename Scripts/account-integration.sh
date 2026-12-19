#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/AccountIntegration.app"
MEETING_CREATOR_APP_OUTPUT="$app" ./Scripts/build-app.sh
python3 Tests/AccountIntegration/run.py "$app/Contents/MacOS/meeting-creator" "${1:-.build/account-integration}"
