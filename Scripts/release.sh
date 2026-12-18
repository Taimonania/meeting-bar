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
: "${MACOS_PROVISIONING_PROFILE:?Set the MeetingCreator Developer ID provisioning profile path.}"
version=$(plutil -extract CFBundleShortVersionString raw App/Info.plist)
release_base=https://github.com/Taimonania/meeting-creator/releases
export SPARKLE_FEED_URL=${SPARKLE_FEED_URL:-"$release_base/latest/download/meetingcreator-appcast.xml"}
RELEASE_URL_PREFIX=${RELEASE_URL_PREFIX:-"$release_base/download/v$version/"}
[[ "$SPARKLE_FEED_URL" == https://*/*.xml && "$RELEASE_URL_PREFIX" == https://* ]] || {
    print -u2 'Use HTTPS for the download directory and the Sparkle appcast URL.'
    exit 1
}
[[ -f ${ENTRA_CONFIG:-App/Entra.default.json} ]] || { print -u2 'Missing MeetingCreator Entra configuration.'; exit 1; }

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
legacy_version=0.1.16
mkdir -p "$output"
upload="$output/MeetingCreator-notary.zip"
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

publish="$output/publish"
mkdir -p "$publish"
primary=$(mktemp -d "$output/primary.XXXXXX")
ditto -c -k --keepParent "$app" "$primary/MeetingCreator-$version.zip"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 \
    -o "$primary/meetingcreator-appcast.xml" --download-url-prefix "${RELEASE_URL_PREFIX%/}/" "$primary"
mv "$primary/MeetingCreator-$version.zip" "$publish/"
mv "$primary/meetingcreator-appcast.xml" "$publish/"
rmdir "$primary"

# Legacy clients find the update by its old bundle filename. Their feed stays on the migration release.
if [[ "$version" == "$legacy_version" ]]; then
    migration=$(mktemp -d "$output/migration.XXXXXX")
    ditto "$app" "$migration/Meeting Bar.app"
    mkdir -p "$migration/updates"
    ditto -c -k --keepParent "$migration/Meeting Bar.app" "$migration/updates/MeetingCreator-Migration-$version.zip"
    "$tools/generate_appcast" --account "$account" --maximum-deltas 0 \
        -o "$migration/updates/appcast.xml" --download-url-prefix "${RELEASE_URL_PREFIX%/}/" "$migration/updates"
    mv "$migration/updates/MeetingCreator-Migration-$version.zip" "$publish/"
    mv "$migration/updates/appcast.xml" "$publish/appcast.xml"
    /usr/bin/find "$migration" -depth -delete
else
    curl -fsSL "$release_base/download/v$legacy_version/appcast.xml" -o "$publish/appcast.xml"
fi

for feed in "$publish/meetingcreator-appcast.xml" "$publish/appcast.xml"; do
    xmllint --noout "$feed"
    signature=$(xmllint --xpath 'string((//*[local-name()="enclosure"])[1]/@*[local-name()="edSignature"])' "$feed")
    [[ -n "$signature" ]] || { print -u2 "Sparkle appcast $feed is missing an EdDSA signature."; exit 1; }
done
print -r -- "$publish"
