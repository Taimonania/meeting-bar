---
name: meeting-creator-ui-check
description: Verify MeetingCreator changes to the macOS popover, sign-in state, people search, meeting creation, or invite presets on a macOS test host.
---

## Run on a macOS test host

Use a clean checkout of the PR head on the configured macOS runner. For remote runs, set `MAC_UI_CHECK_HOST` to the SSH target and connect with `ssh "$MAC_UI_CHECK_HOST"`. Leave other agents' checkouts and running apps alone. Run `Scripts/ui-check.sh --pr NUMBER` in the checkout. The script builds a separate ad-hoc app with Command Line Tools, uses a disposable preset store, and exits its fixture process. It posts the run's PNGs to the PR from the separate `pr-assets` branch as Taimonania.

Publish only screenshots produced by the isolated fixture. Keep screenshots from signed-in sessions and real account data local. Use example names, `@example.invalid` addresses, and `Team Alle` in public evidence.

## Read the result

- **Accessibility flows passed** means Peekaboo checked fixture search and attendee chips, meeting creation, preset save and delete, and sign-in. It sends app-scoped Accessibility actions through Peekaboo.app to the test process. All screenshot pixels come from MeetingCreator itself.
- **App-rendered screenshots only** means the run captured New meeting, Invite presets, and signed out. The Accessibility flow remains unverified. Read `bridge.json` and `permissions.json` in the printed evidence directory. Re-run with `--require-ax` when the Peekaboo.app bridge has Accessibility and the test host has a GUI session. Screen Recording is optional.
- An interaction failure exits nonzero and keeps the logs and any available failure screenshot. Check that the Accessibility identifier still belongs to the same action before updating a selector.

On the MacBook, launch the fixture with `--ui-test --ui-test-time-tabs --screenshot /path/to/flag-focus.png` to verify the flag's Tab order and capture focus on End. This fixture uses key events inside its own window and exits after the check.

After manual fixture or Sparkle checks, stop the fixture process you started and run `Scripts/ensure-installed-app.sh`. Record its normal-mode result in the report. The regular UI check runs this step during cleanup and records it in `installed-app.log`.

Use role-independent identifiers. Keep identifiers like `navigation.new-meeting`, `meeting.create`, `attendees.search`, and `presets.save` when rearranging controls or changing their labels. The routine uses fixture Graph responses and cannot verify live Microsoft behavior.

For an isolated screenshot, launch the build executable with `--ui-test --ui-test-snapshot-only --screenshot /path/to/panel.png`. Add `--ui-test-signed-out` or `--ui-test-page invite-presets` to choose another state. Without snapshot-only, the popover stays open and `SIGUSR1` refreshes the PNG for that fixture process.
