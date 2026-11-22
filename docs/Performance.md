# Performance pass — 0.6.2

- Clipboard previews are computed once when recorded. Filtered search results update only when the query or entries change, rather than during every view redraw/copy-feedback update.
- Music artwork retrieval and thumbnail decoding are deferred until the Music view is visible. Hidden polling also skips the shuffle-property Apple event; repeat and playback position remain current for transition scheduling.
- Animation geometry publishes only changed values. Constant coordinates no longer invalidate observers every display frame.
- Calendar skips hidden refresh work, avoids publishing unchanged permission values, and shows its loading indicator only when no events are available. Existing events remain visible during ordinary refreshes.

The existing bounded histories/caches, serial worker queues, three-second hidden Music polling, display-link shutdown after animation, and idle timer suspension remain in effect.

Validation uses the release build and the existing clipboard, calendar, motion, Music feedback, transition, and tab-order regression checks. These changes reduce identifiable work; no controlled CPU, memory, or battery-life before/after benchmark was performed. Live visual verification was unavailable.

## 0.7.7

- Idle artwork is now a static view with no TimelineView, 3D transform, scaling or shadow modifier. The animated subtree exists only during a flip. Equatable image identity/track identity prevents ordinary parent playback-position updates from rebuilding unchanged artwork; local animation state still updates independently.
- Calendar placements and all-day filtering are cached when the event snapshots or timeline time change. Panel geometry/animation redraws reuse that layout.
- Music polling is stopped when the Music process is absent. Workspace launch/termination notifications reconfigure polling and refresh current state. This removes the three-second idle timer when Music is closed; visible/hidden rates remain one/three seconds when it runs.
- The confirmed finite closing animation and the independent AutoMix ribbon are unchanged.

Release build and existing regression suite validate the update. No controlled before/after CPU, GPU, memory or energy benchmark was performed, and live interaction verification was unavailable.

## 0.7.8 library-status correction

Music library status is now queried by persistent ID against the library playlist using Scripting Bridge's predicate filtering. Checks run only in the visible Music view, at most every three seconds for absent/unknown results and ten seconds for present results; they do not fetch a full local catalog. Add explicitly rechecks membership before writing and verifies again after a duplicate/write response. UI uses a tri-state membership value: unknown disables the add action, absent enables plus, present shows a disabled checkmark. The session-only add cache has been removed. Library verification is independent of the closing and artwork animations.

Verification for 0.7.8: release build, signature verification and all regression checks passed. A read-only live UI check showed the currently playing library song as “In your library” with a disabled checkmark. No library-changing actions were used for verification.

### Library add confirmation (0.7.9)

A successful Apple event no longer requires a returned song object. Library additions receive a bounded 30-second indexing grace period; authoritative membership then takes over. Event errors are verified for up to eight seconds before reporting an unconfirmed add. Verification is scheduled on the serial Music queue without sleeping, repeating the write, or blocking the UI. Returned library persistent IDs are retained as exact aliases (at most 32 additions per Music process) to accommodate a distinct library object. Regression checks cover delayed indexing, empty responses, delayed success after an event error, actual failures, removal, and grace expiry. Live addition of a new song still requires user verification.

### Memory lifetime improvements (0.7.10)

- Album art uses a shared immutable CGImage capped at 96 × 96 pixels for the 48-point Retina cover. A square 32-bit bitmap has 36 KiB of pixel data instead of 144 KiB at 192 × 192, excluding row alignment and framework overhead. No intermediate PNG encoding or second image decode is needed.
- The NSImage fallback draws into a bounded thumbnail instead of creating a full-size TIFF representation. ImageIO source caching is disabled; only the thumbnail is eagerly decoded. Temporary decoding objects are scoped to an autorelease pool.
- Three seconds after Music hides, both controller and worker release artwork. Reopening cancels pending cleanup; hidden polling cannot republish old artwork. Flip-view image references clear on disappearance.
- Camera sessions are created only when opening an authorized mirror, and released after asynchronous shutdown. Revision checks prevent a stale stop completion from disposing a newly reopened session. The preview remains 720p.
- Eight regression executables and the optimized release build pass, including synthetic artwork pixel, dimension, descriptor and malformed-input checks. Camera reopen and visual artwork/animation behavior have not been checked live in this pass. No controlled whole-app memory comparison was performed; a compressed long-running process and freshly restarted process would not be comparable.

### Calendar work reduction (0.7.17)

The visible current-time marker still updates every 30 seconds, but unchanged calendar event queries now use a 120-second fallback. Opening, day changes and EventKit change notifications refresh immediately (notifications retain the existing debounce). This reduces scheduled full-day queries from two per minute to one every two minutes, excluding changes/reopens. Event layout is recalculated only when events or the local day change. EventKit construction is lazy and read temporaries drain in an autorelease pool. No whole-app CPU, memory or energy improvement percentage was measured. Release build and all eight regression groups passed.
# RAM benchmark — 0.7.18, November 17, 2026

On the user's M2 Air, the existing 0.7.17 process reported 61 MiB in `top` after 1 h 52 min. For a closer comparison, both release builds were relaunched unpinned with the same preferences. Starting five seconds after each launch, eight samples of `top -l 8 -s 1 -pid PID -stats pid,mem,cpu` gave 23–24 MiB (median 23) on 0.7.17 and 16 MiB (median 16) on 0.7.18. Values are rounded by `top`. This is one launch per build without panel interaction, not a peak-memory or sustained-use benchmark. Neither camera capture nor expanded panes were profiled.

The expanded controls and selected tab now leave the SwiftUI hierarchy when closing settles. The compact timer and music indicators remain mounted; the expanded body remains available throughout the morph.

