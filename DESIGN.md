# MeetingCreator v1

Use SwiftUI in an AppKit popover on macOS 14+. SwiftPM builds the executable, and Sparkle 2 handles updates. A single executable handles the app, CLI and MCP stdio. This lets all three use the same MSAL identity and avoids a daemon or an extra runtime.

- `MeetingCore` models people, invite presets, calendar events and Teams meeting options. It takes an injectable Graph transport and clock. The create path resolves all guests first, posts one Teams calendar event with a transaction ID, waits briefly for its join URL to resolve, applies the recording settings to the online meeting and reads them back. A partial failure carries the event ID and leaves the calendar entry available for an explicit recording retry.
- The app signs in with a multitenant MSAL public client for work and school accounts and uses the SDK's macOS Keychain cache. The CLI and MCP use silent token acquisition from the installed app executable. The selected tenant and account scope each calendar and meeting session. Directory searches use separate sessions for the configured scope. Organizations can override the default client registration locally. Presets and recent invitees share one local store under Application Support. The first run imports previous per-account files, keeps both versions of conflicting presets under distinct names, and leaves the original files in place.
- The UI keeps individual attendees and presets as separate chips. The draft combines their members and deduplicates by email. CLI and MCP accept addresses, directory names and named presets. Ambiguous names stop creation before sending invitations. MCP speaks JSON-RPC over stdio and exposes search, preset listing, and meeting creation.
- A dedicated smoke test confirms the expected signed-in account, posts with only that account as attendee, verifies the flag and deletes the event even when a later step fails.
- Release bundles use Developer ID, hardened runtime, notarization and the Sparkle EdDSA appcast. GitHub Releases hosts both the versioned download and the Sparkle appcast.

## Microsoft Entra setup

### Approve the bundled registration

An authorized administrator can approve the default application (application ID `0af57d11-084a-41d5-b3db-a841cdcf3d96`) in the target tenant. Use [Microsoft's tenant-wide admin consent procedure](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/grant-admin-consent), or replace `TENANT_ID` in the URL below and open it while signed in as the administrator of that tenant. Review the application and delegated permissions before approving.

```text
https://login.microsoftonline.com/TENANT_ID/adminconsent?client_id=0af57d11-084a-41d5-b3db-a841cdcf3d96
```

Users can then retry sign-in. An administrator can restrict access to assigned users in Enterprise applications if required by organization policy.

### Use your organization's own registration

1. In [Entra App registrations](https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade), register a new app. For use inside one organization, choose **Accounts in this organizational directory only**.
2. Open **Authentication → Add a platform → Mobile and desktop applications** and enter `msauth.com.taimonania.meetingcreator://auth`.
3. Under **API permissions**, add the Microsoft Graph **delegated** permissions `Calendars.ReadWrite`, `OnlineMeetings.ReadWrite`, and `User.ReadBasic.All`. Apply the organization's consent policy. This is a public client and needs no client secret.
4. Sign out of MeetingCreator and quit it. Create `~/Library/Application Support/MeetingCreator/Entra.json` with the public identifiers from the registration overview.

```json
{"clientID":"YOUR_APPLICATION_CLIENT_UUID","tenantID":"YOUR_DIRECTORY_TENANT_UUID"}
```

Reopen MeetingCreator and sign in. The app, CLI and MCP all read the same override. For a multitenant custom registration, omit `tenantID` to allow sign-in from any organization. To restore the bundled default, quit the app, remove the override, and reopen it.

### Publisher verification

The publisher needs a verified Microsoft AI Cloud Partner Program global Partner ID (formerly MPN ID), a configured publisher domain and proof of domain alignment with the Partner Center account. An Application Administrator or Cloud Application Administrator in Entra and an authorized Partner Center administrator are required, with MFA. The verification is submitted on the app's **Branding & properties** page. [Microsoft's publisher verification procedure](https://learn.microsoft.com/en-us/entra/identity-platform/mark-app-as-publisher-verified)

## Build and verify on macOS

```sh
swift run --disable-keychain --disable-netrc MeetingCoreTests
./Scripts/build-app.sh
open -g ".build/MeetingCreator.app"
```

To test authentication, build with the Developer ID identity and macOS provisioning profile below. From the signed app, sign in with the designated test account. The smoke command creates a single test event using that account as the sole attendee, reads the automatic recording flag back from Graph, then deletes the test event. It also deletes the event if a recording step fails.

```sh
".build/MeetingCreator.app/Contents/MacOS/meeting-creator" smoke-test test-user@example.org
```

After the smoke test, create a meeting for the designated account only through **New meeting**. Confirm its recording flag through Graph and remove the event. Exercise directory search and preset listing in the signed-in CLI and MCP. Use the same test account as the sole attendee for any additional invitations. Reopen the app once to check silent sign-in and the shared Keychain cache.

To verify keyboard editing in a disposable fixture, use the built app's
executable with `--ui-test --ui-test-edit-shortcuts --screenshot /path/to/confirmation.png`
on the MacBook. Add `--ui-test-presets expanded` to check the preset name and
member search. The keyboard fixture uses AppKit events in its own window and
exits when the checks finish. Run `Scripts/ensure-installed-app.sh` afterward.

### Verify account switching against fixtures

Run `Scripts/account-integration.sh` on macOS with Python 3 and a GUI session. The script runs a debug app, CLI, and MCP against two fixture accounts and a loopback Graph server. It writes the HTTP log and app-rendered PNGs to `.build/account-integration`. The app sends its synthetic events to its own fixture window.

For a signed read-only check, run the signed app’s executable with `probe-accounts`. The command acquires silent tokens and reports the status of `GET /me` and `GET /me/calendarView` without printing identities or calendar data.

## Sign and release

- Use a Developer ID Application signing identity and a notarytool Keychain profile. Set `NOTARY_KEYCHAIN_PROFILE` if the profile name differs from the default `MeetingCreatorNotary`.
- In [Apple Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list), register the macOS explicit identifier `com.taimonania.meetingcreator`. In [Profiles](https://developer.apple.com/account/resources/profiles/list), generate the matching **Developer ID** profile for the signing certificate. The Keychain entitlement must authorize the app's prefixed identifier, typically through the team wildcard. Set `MACOS_PROVISIONING_PROFILE` to the downloaded profile path.
- After resolving dependencies, generate the app's Sparkle signing key once with `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account meeting-bar`. The private key stays in the signing Mac's Keychain.

```sh
DEVELOPER_ID_APPLICATION="Developer ID Application: …" \
MACOS_PROVISIONING_PROFILE="/path/to/MeetingCreator_Developer_ID.provisionprofile" \
./Scripts/release.sh
```

The release script builds and notarizes a universal app, then stages the ZIP and both Sparkle feeds in `.build/releases/<version>/publish/`. Attach every staged asset to the draft release tagged `v<version>` and publish it as latest. `meetingcreator-appcast.xml` serves MeetingCreator. Keep publishing `appcast.xml` for legacy Meeting Bar installs. It points to the immutable migration ZIP from v0.1.16, signed with the original Sparkle key. Keep that ZIP and both v0.1.16 feeds available.

Increment both bundle version fields for each release. Test Sparkle between signed builds. Run `Scripts/ensure-installed-app.sh` after the update and screenshots and report that the installed app is running in normal mode.

## Fixture UI check

Run `Scripts/ui-check.sh` on a macOS test host from the checkout you want to test. Add `--pr NUMBER` to publish only the isolated fixture captures. The script builds an ad-hoc fixture app with a temporary preset store and fake Microsoft Graph responses. It uses Peekaboo's Accessibility bridge when available and always renders screenshots inside MeetingCreator. See the [verification skill](.agents/skills/meeting-creator-ui-check/SKILL.md) for the checks and permissions.
