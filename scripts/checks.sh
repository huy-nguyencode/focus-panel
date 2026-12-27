#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/checks .build/module-cache
TARGET="$(uname -m)-apple-macosx14.0"
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/IslandPalette.swift Sources/FocusPanel/IslandWindowAnimator.swift Tests/MotionChecks.swift -o .build/checks/motion
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/IslandPalette.swift Sources/FocusPanel/PanelLayout.swift Sources/FocusPanel/ClipboardController.swift Tests/ClipboardChecks.swift -o .build/checks/clipboard
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/MusicControlFeedback.swift Tests/MusicControlChecks.swift -o .build/checks/music-controls
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/MusicTransitionDetector.swift Tests/MusicTransitionChecks.swift -o .build/checks/music-transitions
.build/checks/motion
.build/checks/clipboard
.build/checks/music-controls

.build/checks/music-transitions

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/CalendarTimeline.swift Tests/CalendarChecks.swift -o .build/checks/calendar
.build/checks/calendar

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/TabOrder.swift Tests/TabOrderChecks.swift -o .build/checks/tab-order
.build/checks/tab-order

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/TimerSession.swift Tests/TimerSessionChecks.swift -o .build/checks/timer-session
.build/checks/timer-session

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/PanelLayout.swift Tests/PanelLayoutChecks.swift -o .build/checks/panel-layout
.build/checks/panel-layout

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/ShelfRules.swift Tests/ShelfChecks.swift -o .build/checks/shelf
.build/checks/shelf

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/FocusPanel/MusicLibraryConfirmation.swift Tests/MusicLibraryChecks.swift -o .build/checks/music-library
.build/checks/music-library

swiftc -target "$TARGET" -module-cache-path .build/module-cache -framework ScriptingBridge Sources/FocusPanel/ArtworkDecoder.swift Tests/ArtworkChecks.swift -o .build/checks/artwork
.build/checks/artwork
