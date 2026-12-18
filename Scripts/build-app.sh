#!/bin/zsh
set -euo pipefail
cd -P "$(dirname "$0")/.."
root=$PWD
configuration=${CONFIGURATION:-debug}
app=${MEETING_CREATOR_APP_OUTPUT:-"$root/.build/MeetingCreator.app"}
mkdir -p "$root/.build"
stage=$(mktemp -d "$root/.build/meeting-creator.XXXXXX")
trap 'rm -rf "$stage"' EXIT

typeset -a binaries prefix_flags
# Use an absolute, synthetic root so the compiler cannot resolve it back to the checkout.
prefix_flags=(-Xswiftc -file-prefix-map -Xswiftc "$root=/MeetingCreator"
              -Xcc "-ffile-prefix-map=$root=/MeetingCreator")
if [[ ${UNIVERSAL:-0} == 1 ]]; then
    for arch in arm64 x86_64; do
        build_flags=(--configuration "$configuration" --triple "$arch-apple-macosx14.0"
                     --scratch-path "$root/.build/universal/$arch")
        swift build --disable-keychain --disable-netrc "${build_flags[@]}" "${prefix_flags[@]}" --product meeting-creator >&2
        directory=$(swift build --disable-keychain --disable-netrc "${build_flags[@]}" --show-bin-path)
        binaries+=("$directory/meeting-creator")
    done
else
    swift build --disable-keychain --disable-netrc --configuration "$configuration" "${prefix_flags[@]}" --product meeting-creator >&2
    directory=$(swift build --disable-keychain --disable-netrc --configuration "$configuration" --show-bin-path)
    binaries=("$directory/meeting-creator")
fi

staged_app="$stage/MeetingCreator.app"
contents="$staged_app/Contents"
mkdir -p "$contents"/{MacOS,Frameworks,Resources}
executable="$contents/MacOS/meeting-creator"
for framework in MSAL Sparkle; do
    ditto "$directory/$framework.framework" "$contents/Frameworks/$framework.framework"
done

# Replace build-machine framework paths before combining architecture slices.
relocate() {
    local binary=$1 rpath
    local bundle_rpath='@executable_path/../Frameworks'
    local has_bundle_rpath=0
    while IFS= read -r rpath; do
        if [[ "$rpath" == "$bundle_rpath" ]]; then
            has_bundle_rpath=1
        else
            install_name_tool -delete_rpath "$rpath" "$binary"
        fi
    done < <(otool -l "$binary" | awk '
        $2 == "LC_RPATH" { found = 1; next }
        found && $1 == "path" {
            sub(/^[[:space:]]*path /, "")
            sub(/ \(offset [0-9]+\)$/, "")
            print
            found = 0
        }')
    if (( ! has_bundle_rpath )); then
        install_name_tool -add_rpath "$bundle_rpath" "$binary"
    fi
}

if (( ${#binaries} > 1 )); then
    typeset -a slices
    for binary in "${binaries[@]}"; do
        slice="$stage/meeting-creator-${#slices}"
        cp "$binary" "$slice"
        relocate "$slice"
        slices+=("$slice")
    done
    lipo -create "${slices[@]}" -output "$executable"
    architectures=$(lipo -archs "$executable")
    [[ " $architectures " == *' arm64 '* && " $architectures " == *' x86_64 '* ]] || {
        print -u2 "Expected arm64 and x86_64 slices, got: $architectures"
        exit 1
    }
else
    cp "${binaries[1]}" "$executable"
    relocate "$executable"
fi
# The linker debug map can still contain absolute object and Swift module paths.
xcrun strip -S "$executable"
chmod +x "$executable"

plist="$contents/Info.plist"
cp App/Info.plist "$plist"
cp App/Icons/* "$contents/Resources/"
config=${ENTRA_CONFIG:-App/Entra.default.json}
if [[ -f "$config" ]]; then
    /usr/bin/python3 - "$config" <<'PY'
import json
import re
import sys

with open(sys.argv[1]) as file:
    config = json.load(file)
for key in ("clientID", "tenantID"):
    value = config.get(key)
    if value is None and key == "tenantID":
        continue
    if not isinstance(value, str) or not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", value):
        sys.exit(f"Entra configuration requires a UUID for {key}.")
PY
    cp "$config" "$contents/Resources/Entra.json"
fi

if [[ -n ${SPARKLE_FEED_URL:-} || -n ${SPARKLE_PUBLIC_KEY:-} ]]; then
    [[ ${SPARKLE_FEED_URL:-} == https://* && -n ${SPARKLE_PUBLIC_KEY:-} ]] || {
        print -u2 'Set both the HTTPS Sparkle feed URL and its EdDSA public key.'
        exit 1
    }
    plutil -insert SUFeedURL -string "$SPARKLE_FEED_URL" "$plist"
    plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$plist"
fi
plutil -lint "$plist" >&2

identity=${DEVELOPER_ID_APPLICATION:--}
typeset -a signing
signing=(--force --sign "$identity")
if [[ "$identity" != - ]]; then
    signing+=(--options runtime --timestamp)
fi

sparkle="$contents/Frameworks/Sparkle.framework/Versions/B"
for helper in "$sparkle"/XPCServices/*.xpc(N) "$sparkle/Autoupdate" "$sparkle/Updater.app" "$sparkle"; do
    codesign "${signing[@]}" "$helper" >&2
done
codesign "${signing[@]}" "$contents/Frameworks/MSAL.framework" >&2

if [[ "$identity" != - ]]; then
    : "${MACOS_PROVISIONING_PROFILE:?Set the macOS provisioning profile that authorizes the MSAL Keychain group.}"
    cp "$MACOS_PROVISIONING_PROFILE" "$contents/embedded.provisionprofile"
    security cms -D -i "$MACOS_PROVISIONING_PROFILE" > "$stage/profile.plist"
    app_id=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:com.apple.application-identifier' "$stage/profile.plist")
    bundle_id=$(plutil -extract CFBundleIdentifier raw "$plist")
    prefix=${app_id%%.*}
    [[ "$app_id" == "$prefix.$bundle_id" ]] || {
        print -u2 "Use an explicit provisioning profile for $bundle_id."
        exit 1
    }
    legacy_group=""
    if [[ "$bundle_id" == com.taimonania.meetingcreator ]]; then
        # Keep the new group first. The legacy group is used only to migrate the Anthropic key.
        legacy_id="$prefix.com.taimonania.meetingbar"
        legacy_group="<string>$legacy_id</string>"
        plutil -insert LegacyRecognitionKeychainGroup -string "$legacy_id" "$plist"
    fi
    cat > "$stage/entitlements.plist" <<ENTITLEMENTS
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.application-identifier</key><string>$app_id</string>
    <key>keychain-access-groups</key><array><string>$app_id</string>$legacy_group</array>
</dict>
</plist>
ENTITLEMENTS
    signing+=(--entitlements "$stage/entitlements.plist")
fi
codesign "${signing[@]}" "$staged_app" >&2
codesign --verify --deep --strict "$staged_app"
rm -rf "$app"
mv "$staged_app" "$app"
print -r -- "$app"
