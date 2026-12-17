#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    echo 'Usage: Scripts/ui-check.sh [--require-ax] [--pr NUMBER]'
}

require_ax=false
pr=
while [[ $# -gt 0 ]]; do
    case "$1" in
        --require-ax) require_ax=true; shift ;;
        --pr)
            if [[ ! ${2:-} =~ ^[1-9][0-9]*$ ]]; then usage >&2; exit 2; fi
            pr=$2
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

repo=Taimonania/meeting-creator
if [[ -n "$pr" ]]; then
    export GH_TOKEN="$(gh auth token --user Taimonania)"
    test -n "$GH_TOKEN"
    revision=$(git rev-parse HEAD)
    if [[ -n "$(git status --porcelain)" ||
          "$(gh pr view "$pr" --repo "$repo" --json headRefOid --jq .headRefOid)" != "$revision" ]]; then
        echo 'To post evidence, check out the clean PR head.' >&2
        exit 1
    fi
fi

umask 077
mkdir -p "$PWD/.build/ui-check"
output=$(mktemp -d "$PWD/.build/ui-check/run.XXXXXX")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/meeting-creator-ui-check.XXXXXX")
app="$scratch/MeetingCreator UI Test.app"
binary="$app/Contents/MacOS/MeetingCreator"
pid=
capture_path="$scratch/popover.png"
peekaboo=${PEEKABOO_BIN:-/opt/homebrew/bin/peekaboo}
bridge=${PEEKABOO_BRIDGE_SOCKET:-"$HOME/Library/Application Support/Peekaboo/bridge.sock"}

stop_app() {
    if [[ -n "$pid" ]]; then
        kill -TERM "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
        pid=
    fi
}

wait_for_capture() {
    local attempt
    for ((attempt=0; attempt<60; attempt++)); do
        if [[ -s "$capture_path" ]]; then return 0; fi
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 0.2
    done
    echo "The fixture app did not write a screenshot. See $output/app.log." >&2
    return 1
}

capture() {
    local name=$1
    rm -f "$capture_path"
    kill -USR1 "$pid"
    wait_for_capture
    cp "$capture_path" "$output/$name.png"
}

cleanup() {
    local status=$?
    if [[ "$status" != 0 && -n "$pid" ]]; then capture failure || true; fi
    stop_app
    rm -rf "$scratch"
    echo "Evidence: $output"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Building an ad-hoc fixture app on $(hostname)."
env -u DEVELOPER_ID_APPLICATION -u MACOS_PROVISIONING_PROFILE -u SPARKLE_FEED_URL -u SPARKLE_PUBLIC_KEY \
    CONFIGURATION=debug UNIVERSAL=0 MEETING_CREATOR_APP_OUTPUT="$app" \
    ./Scripts/build-app.sh > "$output/build.log" 2>&1 || { cat "$output/build.log" >&2; exit 1; }
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.taimonania.meetingcreator.uitest "$plist"
plutil -replace CFBundleName -string 'MeetingCreator UI Test' "$plist"
plutil -replace CFBundleDisplayName -string 'MeetingCreator UI Test' "$plist"
plutil -remove CFBundleURLTypes "$plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

start_app() {
    stop_app
    rm -f "$capture_path"
    TMPDIR="$scratch/" "$binary" --ui-test --screenshot "$capture_path" "$@" >> "$output/app.log" 2>&1 &
    pid=$!
    wait_for_capture
}

snapshot() {
    local name=$1
    shift
    TMPDIR="$scratch/" "$binary" --ui-test --ui-test-snapshot-only \
        --screenshot "$output/$name.png" "$@" >> "$output/app.log" 2>&1
    if [[ ! -s "$output/$name.png" ]]; then
        echo "The fixture app did not write $name.png. See $output/app.log." >&2
        return 1
    fi
}

bridge_run() {
    "$peekaboo" "$@" --bridge-socket "$bridge" --input-strategy actionOnly --json
}

verify() {
    bridge_run verify --pid "$pid" --timeout 5s "$@" >> "$output/ax.log"
}

press() {
    bridge_run action AXPress --pid "$pid" --on "$1" --foreground >> "$output/ax.log"
}

set_value() {
    bridge_run set-value "$2" --pid "$pid" --on "$1" --no-auto-focus >> "$output/ax.log"
}

ax_available=false
if [[ -x "$peekaboo" ]] && command -v jq >/dev/null &&
   bridge_run bridge status > "$output/bridge.json" &&
   jq -e '.data.selected.source | strings | select(. != "local")' "$output/bridge.json" >/dev/null &&
   bridge_run permissions > "$output/permissions.json" &&
   jq -e 'any(.data.permissions[]; .name == "Accessibility" and .isGranted == true)' "$output/permissions.json" >/dev/null; then
    ax_available=true
fi

if $ax_available; then
    start_app
    cp "$capture_path" "$output/01-new-meeting.png"
    verify --on meeting.title --exists
    set_value attendees.search Anna
    verify --on attendees.result.anna@example.invalid --exists
    press attendees.result.anna@example.invalid
    verify --on attendees.remove.person.anna@example.invalid --exists
    capture 02-attendee-chip
    set_value meeting.title 'UI fixture meeting'
    verify --on meeting.create --enabled
    press meeting.create
    verify --on meeting.join --exists
    capture 03-created-meeting

    press navigation.invite-presets
    verify --on presets.saved --exists
    set_value presets.name 'UI fixture preset'
    set_value presets.people.search Carla
    verify --on presets.people.result.carla@example.invalid --exists
    press presets.people.result.carla@example.invalid
    press presets.save
    verify --on presets.delete --exists
    verify --on presets.people.remove.person.carla@example.invalid --exists
    capture 04-saved-preset
    press presets.delete
    verify --on presets.name --value-equals ''

    start_app --ui-test-signed-out
    cp "$capture_path" "$output/05-signed-out.png"
    verify --on account.sign-in --exists
    press account.sign-in
    verify --on account.username --exists
    capture 06-signed-in
    result='Peekaboo Accessibility flows and app-rendered screenshots passed.'
else
    snapshot 01-new-meeting
    snapshot 04-invite-presets --ui-test-page invite-presets
    snapshot 05-signed-out --ui-test-signed-out
    result='App-rendered screenshots only. Peekaboo Bridge Accessibility was unavailable.'
fi
stop_app
echo "$result" | tee "$output/result.txt"

if ! $ax_available && $require_ax; then exit 1; fi

if [[ -n "$pr" ]]; then
    "$PWD/Scripts/post-ui-check.sh" "$pr" "$output"
fi
