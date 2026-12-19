# MeetingCreator

MeetingCreator is a macOS 14+ menu bar app for scheduling Microsoft Teams meetings. Type a German meeting sentence, review the time and guests, then send the calendar invitation. Save groups as reusable invite presets and choose whether Teams starts recording automatically.

<img src="docs/images/meeting.webp" width="267" alt="New meeting with a recognized Sprint Review sentence, an editable time flag, Team Alle attendee pills, and the invitation summary"> <img src="docs/images/presets.webp" width="267" alt="Invite presets with Team Alle expanded and its example members shown as pills"> <img src="docs/images/recognition.webp" width="267" alt="Recognition settings with a sample Microsoft account and the automatic provider order">

## Install and schedule a meeting

1. Download `MeetingCreator-<version>.zip` from the [latest release](https://github.com/Taimonania/meeting-creator/releases/latest). Unzip it, drag **MeetingCreator.app** to **Applications**, and open it.
2. Click the Lämpchen icon in the menu bar and sign in with a Microsoft 365 work or school account.
3. Type `Sprint Review morgen 13:30 mit Team Alle ohne Jonas, 45 min`. Create **Team Alle** under **Vorlagen** first, or type the names of people in your directory.
4. Check the invitation card. Click the time flag to edit the start, end, or duration. Click an empty part of the time band to place the meeting or drag there to draw a new time window. Swipe over the band or use its arrows to see earlier or later hours. Click the recording stamp to change automatic recording and send with the button or **⌘↩**.

## Accounts and people search

Add a Microsoft 365 work or school account in **Einstellungen**. Choose the sender from the **als** menu under the sentence, or end the sentence with `als <account>` and press Return. Use the domain displayed in the menu or the full account address. Check the **Von** line above Send. Your selected recipients, presets, and recent invitees carry over when you switch.

By default, **Personensuche** searches all signed-in directories and shows the source of each result. Choose **Einstellungen → Meetings → Personensuche → Nur Verzeichnis des Absenders** to search only that directory. Invitations always use the selected sender and the chosen email addresses.

## Sentence recognition

Open your avatar → **Einstellungen** → **Erkennung**. **Automatisch** uses the first enabled, available provider in this order.

1. **Claude Code** requires opt-in and a signed-in Claude subscription. On an error or timeout, automatic mode tries the next available provider.
2. **Apple Intelligence** runs locally on supported Macs with macOS 26+. Set macOS and Siri to the same supported language. [Apple Intelligence requirements](https://support.apple.com/en-us/121115)
3. **Anthropic API** requires opt-in and an API key stored in Keychain. Requests are billed to that key.
4. **Einfache Erkennung** handles common German phrases locally.

Cloud providers receive the sentence and the names of your presets. The popover, CLI, and MCP share this setting.

## CLI and MCP

Sign in through the app first. The same executable handles CLI and MCP.

```sh
meeting_creator="/Applications/MeetingCreator.app/Contents/MacOS/meeting-creator"
"$meeting_creator" presets
"$meeting_creator" create --sentence "Sprint Review morgen 13:30 mit Team Alle, 45 min"
```

Use `--account <upn>` to choose a sender for one CLI invocation. MCP tools accept the optional `account` field. Directory searches follow the app’s **Personensuche** setting. Run `"$meeting_creator" --help` for structured arguments. `create` sends invitations. For MCP, open **Einstellungen → CLI & MCP** to copy JSON or Codex configuration. The server name is `meeting-creator`, with the executable above and `mcp` as its sole argument.

## Microsoft 365 administrator approval

An external Microsoft Entra tenant may require administrator consent for the bundled registration. MeetingCreator uses delegated Graph permissions for calendar invitations, online meeting options, and directory search. [Admin consent and custom registrations](DESIGN.md#microsoft-entra-setup) · [Microsoft's consent guide](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/grant-admin-consent)

[Build, test, and release](DESIGN.md#build-and-verify-on-macos)
