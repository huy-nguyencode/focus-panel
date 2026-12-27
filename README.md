# Focus Panel

A personal native macOS notch utility with a dark interface and a distinct color for each view. Current version: **0.8.0**.

The menu shows the running version and build. **Check for Updates…** compares it with the app bundle on disk and tells you when a newer local build is ready to reopen.

## Run

Double-click **Focus Panel.app**. It runs without a Dock icon; hover over the physical notch to open it. The menu-bar icon shows the version, checks for a newer local build, and quits. Pin the panel from its top bar. Drag the navigation icons left or right to reorder views; the order is saved between launches. No installer, Xcode, Terminal command, or Codex session is needed to use the app.

Home is the default tab; after a relaunch the panel starts on Focus if a session is unfinished or has just ended. Click **Connect Calendar** there and approve the macOS calendar prompt to display events.

## Features

- Home: today's date, the current or next meeting, event details, battery level, and a scrollable Calendar timeline for the current day, with ongoing/overlapping events and all-day summaries.
- Focus: 15-minute, 30-minute, one-hour, and custom durations; pause, reset with a six-second Undo, and persisted timer state. A progress line sits under the timer beside the notch.
- Shelf: drag a file over the island to reveal the shelf; retain up to 20 original file/folder paths.
- Music: artwork, playback, seeking, shuffle/repeat, Favorite, Add to Library, and a silver-white transition ribbon.
- Clipboard: automatic, session-only text history with search, exact copy-back, up to 10 pins, and clear with a six-second Undo.
- Keyboard: ⌘1–⌘6 switch views in their current order once the panel has keyboard focus (click it first).

The transition wave uses an estimated five-second lead-in near a song's end; it cannot read exact AutoMix timing.

## Project structure

```text
Focus Panel.app     Current runnable app
Sources/FocusPanel/ Swift source (bundle ID stays local.personal.Perch to keep settings)
Tests/              Regression checks
scripts/            Build and check commands
Package.swift       Swift package manifest
docs/Usage.md       Daily use and permissions
docs/Security review.md  Security review and limitations
```

## Development

Requires macOS 14+ and Apple's Command Line Tools. Build the app with:

```sh
zsh scripts/build.sh
```

Run checks with:

```sh
zsh scripts/checks.sh
```

The build uses the system Swift compiler, Apple frameworks, whole-module optimization, and local ad-hoc signing. There are no third-party package dependencies. `.build` is disposable and recreated automatically. Clipboard checks use an isolated pasteboard.

The old archive, release ZIPs, scratch files, and accumulated caches have been removed from this folder.

Mirror: choose the camera tab for a quick mirrored preview. Camera permission is requested only after Open camera; no audio input or recording output is configured. Switching tabs, closing the panel, turning it off, or sleeping stops the capture session.

When idle, the collapsed island is invisible and its hover region matches the physical notch. Hover there to open it. Music and active/paused timers retain their compact indicators. Launch starts collapsed unless pinned.

Calendar timeline: scroll vertically through today, midnight to midnight; the viewport shows a little under three and a half hours at a time and opens at the current-time line, or slightly earlier to show the title of a meeting in progress, including after reopening; near midnight, scrolling stops at the visible 12 AM day boundary. The compact notch has no decorative logo.

Click the Focus countdown to edit its duration inline (1–1,440 whole minutes). Return or the checkmark sets the new countdown, ready to start; Escape or the × discards the edit. Custom durations persist across launches.
