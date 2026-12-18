# Meeting Bar

Meeting Bar is a macOS 14+ menu bar app for Microsoft 365 organizations. It creates Teams calendar invitations with configurable automatic recording.

## Install from a team release

1. Download the Meeting Bar ZIP from [GitHub Releases](https://github.com/Taimonania/meeting-bar/releases/latest) and open it.
2. Drag **Meeting Bar.app** to **Applications** and open it.
3. Click the video icon in the menu bar and choose **Sign in with Microsoft**. Use your Microsoft 365 work or school account. If Microsoft asks for administrator approval, see the consent section below.
4. Type a meeting in the Satzzeile, for example `Sprint Review morgen 13:30 mit AGS Alle ohne Jonas, 45 min`. You can edit the invitation card and send with **⌘↩**.
5. Open **Einladungsvorlagen** from the gear menu to save groups. Search for people and groups in the card. Expand a group pill to exclude or restore members for this meeting.

The red **WIRD AUFGEZEICHNET** stamp toggles automatic recording and transcription. Teams starts transcription with recording when your organization's policy allows it. Either setting leaves manual recording and transcription enabled at the meeting level.

Free-form sentences use Apple Intelligence on supported Macs with macOS 26 or later. When the on-device model is unavailable, the sentence field understands common German dates, times, durations, and `mit` or `ohne` lists. The card works on all supported Macs.

## CLI and MCP

Use the installed app executable after signing in through the menu. It shares the app's account and presets.

```sh
meeting_bar="/Applications/Meeting Bar.app/Contents/MacOS/MeetingBar"
"$meeting_bar" search Michael
"$meeting_bar" presets
"$meeting_bar" create --title "AGS sync" --start "tomorrow 13:30" --duration 30 --preset "AGS Team"
"$meeting_bar" create --sentence "AGS Sync morgen 13:30 mit AGS Team, 30 min"
"$meeting_bar" create --title "No automatic capture" --start "tomorrow 14:30" --record-automatically false
```

A plain time such as `13:30` means today in the Mac's time zone. Specify a date or `tomorrow` for later days. The create command accepts repeatable `--attendee` and `--preset` options. Use an email address when a directory name is ambiguous. Creation sends invitations to the resolved attendees. If Graph cannot verify the recording settings after it creates the calendar event, the command returns the event ID. Avoid repeating the create command because the calendar event already exists.

Use CLI `--sentence` or MCP `sentence` to submit the same German sentence as the popover. Choose the sentence or the structured title, start, duration, attendee, and preset fields. You can pass the recording option with either form.

The CLI uses `--record-automatically true|false` and MCP `create_meeting` uses the Boolean `record_automatically`. The default is `true`. The legacy CLI flags `--record-video` and `--record-transcript` and MCP parameters `record_video` and `record_transcript` are still accepted. When the new option is omitted, either legacy `false` value opts out of automatic capture.

For an MCP client with a local stdio server configuration:

```json
{
  "mcpServers": {
    "meeting-bar": {
      "command": "/Applications/Meeting Bar.app/Contents/MacOS/MeetingBar",
      "args": ["mcp"]
    }
  }
}
```

For Codex, add this block to `~/.codex/config.toml`.

```toml
[mcp_servers.meeting-bar]
command = "/Applications/Meeting Bar.app/Contents/MacOS/MeetingBar"
args = ["mcp"]
```

## Sentence recognition

Open the gear menu → **Satzerkennung** to choose a provider. Automatic mode uses
available, enabled providers in this order.

1. **Apple Intelligence** runs on the Mac. Meeting Bar requires macOS 26 or
   later for this provider. Set macOS and Siri to the same supported language
   and let the model finish downloading. [Apple Intelligence requirements](https://support.apple.com/en-us/121115)
2. **Claude Code** requires opt-in and a signed-in Claude subscription.
   Choose Haiku or Sonnet, override the detected executable, or run the
   sample test in the settings.
3. **Anthropic API** requires opt-in and your API key. Meeting Bar stores the
   key in Keychain. Requests are billed to that key.
4. **Nur einfache Erkennung** handles common German phrases locally.

Cloud providers process the sentence and the names of your local presets.
The test buttons only parse a sample sentence. The popover, CLI and MCP share
the provider settings for your macOS user.

## Microsoft Entra consent

Meeting Bar defaults to a public multitenant app registration for Microsoft 365 work and school accounts. It uses delegated Microsoft Graph permissions: `Calendars.ReadWrite` for calendar invitations, `OnlineMeetings.ReadWrite` for recording options, and `User.ReadBasic.All` for directory search. Teams and Exchange Online availability and organization policy still apply. [Microsoft Graph permissions](https://learn.microsoft.com/en-us/graph/permissions-reference)

The bundled app registration has an unverified publisher. Microsoft's risk-based consent policy blocks user consent for most newly registered unverified multitenant apps requesting more than basic sign-in in another tenant. Organizations can also restrict user consent through their own policy. Plan for an administrator to approve Meeting Bar in an external tenant. [Publisher verification and risk-based consent](https://learn.microsoft.com/en-us/entra/identity-platform/publisher-verification-overview) · [User consent policies](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/configure-user-consent)

### Approve the bundled registration

An authorized administrator can approve the default application (application ID `0af57d11-084a-41d5-b3db-a841cdcf3d96`) in the target tenant. Use [Microsoft's tenant-wide admin consent procedure](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/grant-admin-consent), or replace `TENANT_ID` in the URL below and open it while signed in as the administrator of that tenant. Review the application and delegated permissions before approving.

```text
https://login.microsoftonline.com/TENANT_ID/adminconsent?client_id=0af57d11-084a-41d5-b3db-a841cdcf3d96
```

Users can then retry sign-in. An administrator can restrict access to assigned users in Enterprise applications if required by organization policy.

### Use your organization's own registration

1. In [Entra App registrations](https://entra.microsoft.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade), register a new app. For use inside one organization, choose **Accounts in this organizational directory only**.
2. Open **Authentication → Add a platform → Mobile and desktop applications** and enter `msauth.com.taimonania.meetingbar://auth`.
3. Under **API permissions**, add the three Microsoft Graph **delegated** permissions listed above. Apply the organization's consent policy. This is a public client and needs no client secret.
4. Sign out of Meeting Bar and quit it. Create `~/Library/Application Support/Meeting Bar/Entra.json` with the public identifiers from the registration overview.

```json
{"clientID":"YOUR_APPLICATION_CLIENT_UUID","tenantID":"YOUR_DIRECTORY_TENANT_UUID"}
```

Reopen Meeting Bar and sign in. The app, CLI and MCP all read the same override. For a multitenant custom registration, omit `tenantID` to allow sign-in from any organization. To restore the bundled default, quit the app, remove the override, and reopen it.

### Publisher verification

The publisher needs a verified Microsoft AI Cloud Partner Program global Partner ID (formerly MPN ID), a configured publisher domain and proof of domain alignment with the Partner Center account. An Application Administrator or Cloud Application Administrator in Entra and an authorized Partner Center administrator are required, with MFA. The verification is submitted on the app's **Branding & properties** page. [Microsoft's publisher verification procedure](https://learn.microsoft.com/en-us/entra/identity-platform/mark-app-as-publisher-verified)

## Build and verify on macOS

```sh
swift run --disable-keychain --disable-netrc MeetingCoreTests
./Scripts/build-app.sh
open -g ".build/Meeting Bar.app"
```

To test authentication, build with the Developer ID identity and macOS provisioning profile below. From the signed app, sign in with the designated test account. The smoke command creates a single test event using that account as the sole attendee, reads the automatic recording flag back from Graph, then deletes the test event. It also deletes the event if a recording step fails.

```sh
".build/Meeting Bar.app/Contents/MacOS/MeetingBar" smoke-test test-user@example.org
```

After the smoke test, create a meeting for the designated account only through **New meeting**. Confirm its recording flag through Graph and remove the event. Exercise directory search and preset listing in the signed-in CLI and MCP. Use the same test account as the sole attendee for any additional invitations. Reopen the app once to check silent sign-in and the shared Keychain cache.

To verify keyboard editing in a disposable fixture, use the built app's
executable with `--ui-test --ui-test-edit-shortcuts --screenshot /path/to/confirmation.png`
on the MacBook. Add `--ui-test-presets expanded` to check the preset name and
member search. The keyboard fixture uses AppKit events in its own window and
exits when the checks finish. Run `Scripts/ensure-installed-app.sh` afterward.

## Sign and release

- Use the personal Developer ID Application identity used for Desk Layouter and its `DeskLayouterNotary` Keychain profile, or set `NOTARY_KEYCHAIN_PROFILE`.
- In [Apple Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list), register the macOS explicit identifier `com.taimonania.meetingbar`. In [Profiles](https://developer.apple.com/account/resources/profiles/list), generate the matching **Developer ID** profile for the signing certificate. The Keychain entitlement must authorize the app's prefixed identifier, typically through the team wildcard. Set `MACOS_PROVISIONING_PROFILE` to the downloaded profile path.
- After resolving dependencies, generate the app's Sparkle signing key once with `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account meeting-bar`. The private key stays in the signing Mac's Keychain.

```sh
DEVELOPER_ID_APPLICATION="Developer ID Application: …" \
MACOS_PROVISIONING_PROFILE="/path/to/MeetingBar.provisionprofile" \
./Scripts/release.sh
```

The release script builds a universal app, signs it inside-out, submits it to Apple, staples the accepted ticket, and makes a signed Sparkle appcast and installation ZIP under `.build/releases/<version>/publish/`. It defaults to the latest GitHub Release for the appcast and the versioned release URL for the ZIP. Attach both assets to a draft release tagged `v<version>` before publishing. Retain prior versioned downloads and increment both bundle version fields for each release. Test a Sparkle update between signed builds. After the update and any manual screenshots, run `Scripts/ensure-installed-app.sh` as the last step. Confirm in the release report that the installed app is running in normal mode.

## Fixture UI check

Run `Scripts/ui-check.sh` on nelf from the checkout you want to test. Add `--pr NUMBER` to publish the screenshots. The script builds an ad-hoc fixture app with a temporary preset store and fake Microsoft Graph responses. It uses Peekaboo's Accessibility bridge when available and always renders screenshots inside Meeting Bar. See the [verification skill](.agents/skills/meeting-bar-ui-check/SKILL.md) for the checks and permissions.
