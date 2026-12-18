#!/bin/bash
set -euo pipefail

app='/Applications/MeetingCreator.app'
if [[ ! -d "$app" ]]; then app='/Applications/Meeting Bar.app'; fi
if [[ ! -d "$app" ]]; then
    echo "Installed app check skipped. No MeetingCreator or legacy Meeting Bar bundle."
    exit 0
fi
plist="$app/Contents/Info.plist"
bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
case "$bundle_id" in
    com.taimonania.meetingcreator) executable="$app/Contents/MacOS/meeting-creator" ;;
    com.taimonania.meetingbar)
        [[ "$app" == '/Applications/Meeting Bar.app' ]] || exit 1
        executable="$app/Contents/MacOS/MeetingBar" ;;
    *) echo "Could not verify the installed bundle at $app." >&2; exit 1 ;;
esac
[[ -x "$executable" ]] || { echo "Missing installed executable at $executable." >&2; exit 1; }
name=$(plutil -extract CFBundleDisplayName raw "$plist")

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
        wait_for_normal || { echo "Installed $name did not start in normal mode." >&2; exit 1; }
    fi
    sleep 1
fi

pid=$(normal_pid)
if [[ -z "$pid" ]]; then
    echo "Installed $name exited before the final check." >&2
    exit 1
fi
echo "Installed $name is running in normal mode (PID $pid)."
