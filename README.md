# Focus Panel

A personal native macOS notch utility with a minimal monochrome interface and a color battery indicator. Current version: **0.7.24**.

The menu shows the running version and build. **Check for Updates…** compares it with the app bundle on disk and tells you when a newer local build is ready to reopen.

## Run

Double-click **Focus Panel.app**. It runs without a Dock icon; hover over the physical notch to open it. Use the menu-bar icon to open, pin, preview the transition wave, or quit. Drag the navigation icons left or right to reorder views; the order is saved between launches. No installer, Xcode, Terminal command, or Codex session is needed to use the app.

Home is the default tab. Click **Connect Calendar** there and approve the macOS calendar prompt to display events.

## Features

- Home: today's date and a scrollable Calendar timeline for the current day, with ongoing/overlapping events and all-day summaries.
- Focus: 15-minute, 30-minute, and one-hour presets; pause/reset and persisted timer state.
- Shelf: drag a file over the island to reveal the shelf; retain up to 20 original file/folder paths.
- Music: artwork, playback, seeking, shuffle/repeat, Favorite, Add to Library, and a silver-white transition ribbon.
- Clipboard: automatic, session-only text history with search, exact copy-back, and clear.
- Battery: a charge-based gradient and charging status.

The transition wave uses an estimated five-second lead-in near a song's end; it cannot read exact AutoMix timing.

## Project structure

```text
Focus Panel.app     Current runnable app
Sources/Perch/      Swift source (internal target name retained for settings compatibility)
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

When idle, the collapsed island is invisible and its hover region matches the physical notch. Hover there to open it. Music, active/paused timers, and the transition preview retain their compact indicators. Launch starts collapsed unless pinned.

Calendar timeline: scroll vertically through today, midnight to midnight; the viewport shows approximately three hours at a time and opens at the current-time line, including after reopening; near midnight, scrolling stops at the visible 12 AM day boundary. The compact notch has no decorative logo.

Click the Focus countdown to edit its duration inline (1–1,440 whole minutes). Return or the checkmark sets the new countdown, ready to start; Escape or the × discards the edit. Custom durations persist across launches.
