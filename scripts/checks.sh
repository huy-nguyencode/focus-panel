#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/checks .build/module-cache
TARGET="$(uname -m)-apple-macosx14.0"
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/IslandPalette.swift Sources/Perch/IslandWindowAnimator.swift Tests/MotionChecks.swift -o .build/checks/motion
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/IslandPalette.swift Sources/Perch/ClipboardController.swift Tests/ClipboardChecks.swift -o .build/checks/clipboard
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/MusicControlFeedback.swift Tests/MusicControlChecks.swift -o .build/checks/music-controls
swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/MusicTransitionDetector.swift Tests/MusicTransitionChecks.swift -o .build/checks/music-transitions
.build/checks/motion
.build/checks/clipboard
.build/checks/music-controls

.build/checks/music-transitions

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/CalendarTimeline.swift Tests/CalendarChecks.swift -o .build/checks/calendar
.build/checks/calendar

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/TabOrder.swift Tests/TabOrderChecks.swift -o .build/checks/tab-order
.build/checks/tab-order

swiftc -target "$TARGET" -module-cache-path .build/module-cache Sources/Perch/MusicLibraryConfirmation.swift Tests/MusicLibraryChecks.swift -o .build/checks/music-library
.build/checks/music-library

swiftc -target "$TARGET" -module-cache-path .build/module-cache -framework ScriptingBridge Sources/Perch/ArtworkDecoder.swift Tests/ArtworkChecks.swift -o .build/checks/artwork
.build/checks/artwork
