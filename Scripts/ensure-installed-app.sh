#!/bin/bash
set -euo pipefail

app='/Applications/Meeting Bar.app'
executable="$app/Contents/MacOS/MeetingBar"
if [[ ! -d "$app" ]]; then
    echo "Installed Meeting Bar check skipped. No app at $app."
    exit 0
fi
if [[ ! -x "$executable" ||
      $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") != com.taimonania.meetingbar ]]; then
    echo "Could not verify the installed Meeting Bar bundle at $app." >&2
    exit 1
fi

normal_pid() {
    ps -axww -o pid=,command= | awk -v executable="$executable" '
        { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "") }
        $0 == executable && !found { print pid; found = 1 }
    '
}

wait_for_normal() {
    local attempt
    for ((attempt=0; attempt<20; attempt++)); do
        if [[ -n $(normal_pid) ]]; then return 0; fi
        sleep 0.25
    done
    return 1
}

if [[ -z $(normal_pid) ]]; then
    # Prefer the usual Launch Services path. A fixture with the same bundle ID may already be open.
    open -g "$app"
    if ! wait_for_normal; then
        open -g -n "$app"
        wait_for_normal || { echo "Installed Meeting Bar did not start in normal mode." >&2; exit 1; }
    fi
    sleep 1
fi

pid=$(normal_pid)
if [[ -z "$pid" ]]; then
    echo "Installed Meeting Bar exited before the final check." >&2
    exit 1
fi
echo "Installed Meeting Bar is running in normal mode (PID $pid)."
