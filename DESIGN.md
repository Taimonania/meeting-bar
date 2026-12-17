# MeetingCreator v1

Use SwiftUI in an AppKit popover on macOS 14+. SwiftPM builds the executable, and Sparkle 2 handles updates. A single executable handles the app, CLI and MCP stdio. This lets all three use the same MSAL identity and avoids a daemon or an extra runtime.

- `MeetingCore` models people, invite presets, calendar events and Teams meeting options. It takes an injectable Graph transport and clock. The create path resolves all guests first, posts one Teams calendar event with a transaction ID, waits briefly for its join URL to resolve, applies the recording settings to the online meeting and reads them back. A partial failure carries the event ID and leaves the calendar entry available for an explicit recording retry.
- The app signs in with a multitenant MSAL public client for work and school accounts and uses the SDK's macOS Keychain cache. The CLI and MCP use silent token acquisition from the installed app executable. The selected tenant and account scope each Graph session. Organizations can override the default client registration locally. Presets live in per-account local files under Application Support and contain no credentials.
- The UI keeps individual attendees and presets as separate chips. The draft combines their members and deduplicates by email. CLI and MCP accept addresses, directory names and named presets. Ambiguous names stop creation before sending invitations. MCP speaks JSON-RPC over stdio and exposes search, preset listing, and meeting creation.
- A dedicated smoke test confirms the expected signed-in account, posts with only that account as attendee, verifies the flag and deletes the event even when a later step fails.
- Release bundles use Developer ID, hardened runtime, notarization and the Sparkle EdDSA appcast. GitHub Releases hosts both the versioned download and the Sparkle appcast.

MeetingCreator uses a new bundle ID and Keychain group. A sign-in initializes its own cache and copies missing account-scoped presets from Meeting Bar. The previous app keeps its own credentials and updater. MeetingCreator reads the separate `update-feed` appcast so older Meeting Bar builds stay on their final release.
