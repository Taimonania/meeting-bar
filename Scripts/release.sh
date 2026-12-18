#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

restore_installed_app() {
    local release_status=$?
    if ! Scripts/ensure-installed-app.sh >&2 && [[ "$release_status" == 0 ]]; then
        release_status=1
    fi
    exit "$release_status"
}
trap restore_installed_app EXIT

: "${DEVELOPER_ID_APPLICATION:?Set the Desk Layouter Developer ID Application signing identity.}"
: "${MACOS_PROVISIONING_PROFILE:?Set the Meeting Bar Developer ID provisioning profile path.}"
version=$(plutil -extract CFBundleShortVersionString raw App/Info.plist)
release_base=https://github.com/Taimonania/meeting-bar/releases
export SPARKLE_FEED_URL=${SPARKLE_FEED_URL:-"$release_base/latest/download/appcast.xml"}
RELEASE_URL_PREFIX=${RELEASE_URL_PREFIX:-"$release_base/download/v$version/"}
[[ "$SPARKLE_FEED_URL" == https://*/appcast.xml && "$RELEASE_URL_PREFIX" == https://* ]] || {
    print -u2 'Use HTTPS for the download directory and the appcast.xml URL.'
    exit 1
}
[[ -f ${ENTRA_CONFIG:-App/Entra.default.json} ]] || { print -u2 'Missing Meeting Bar Entra configuration.'; exit 1; }

profile=${NOTARY_KEYCHAIN_PROFILE:-DeskLayouterNotary}
account=${SPARKLE_KEY_ACCOUNT:-meeting-bar}
tools=".build/artifacts/sparkle/Sparkle/bin"
swift package --disable-keychain --disable-netrc resolve >&2
export SPARKLE_PUBLIC_KEY=$("$tools/generate_keys" --account "$account" -p)
[[ -n "$SPARKLE_PUBLIC_KEY" ]] || {
    print -u2 "Create the Sparkle signing key with $tools/generate_keys --account $account."
    exit 1
}
app=$(UNIVERSAL=1 CONFIGURATION=release ./Scripts/build-app.sh)
output="$PWD/.build/releases/$version"
mkdir -p "$output"
upload="$output/MeetingBar-notary.zip"
ditto -c -k --keepParent "$app" "$upload"
receipt="$output/notary-receipt.json"
xcrun notarytool submit "$upload" --keychain-profile "$profile" --wait --output-format json > "$receipt"
[[ $(plutil -extract status raw "$receipt") == Accepted ]] || {
    print -u2 "Apple did not accept the app. See $receipt."
    exit 1
}
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"

mkdir -p "$output/publish"
ditto -c -k --keepParent "$app" "$output/publish/MeetingBar-$version.zip"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 \
    --download-url-prefix "${RELEASE_URL_PREFIX%/}/" "$output/publish"
xmllint --noout "$output/publish/appcast.xml"
signature=$(xmllint --xpath 'string((//*[local-name()="enclosure"])[1]/@*[local-name()="edSignature"])' "$output/publish/appcast.xml")
[[ -n "$signature" ]] || { print -u2 'Sparkle appcast is missing an EdDSA signature.'; exit 1; }
print -r -- "$output/publish"
