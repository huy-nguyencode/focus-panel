# Review update — 0.7.17, November 17, 2026

Reviewed calendar, clipboard, artwork, Music command handling, file shelf, camera lifetime, custom timer, package manifest, and release packaging. No high/critical vulnerability identified in this scoped source inspection; this is not a penetration test or an OS/framework CVE audit.

Fixed: calendar results now require the same visibility generation and local day before publication, preventing stale reads from repopulating the UI across close/reopen or midnight. Encoded artwork dimensions are checked before thumbnail decoding (maximum 40 million pixels, alongside the existing 10 MB input limit). Source headers and NSImage rendering still depend on system decoders; these limits are not a strict peak-allocation guarantee.

Remaining risks: app is ad-hoc signed, unsandboxed, without hardened runtime or notarization. Unmarked secrets may enter automatic clipboard history; retained text is memory-only but not securely erased. Reading pasteboard text can allocate before the retention-size check. Calendar permission grants full event access although this code only reads today's events. Shelf paths/settings are unencrypted preferences. Music identity checks and writes are separate events and not atomic. No third-party package dependencies or application network/subprocess execution paths were found in the reviewed code. Linked libraries are Apple system libraries/frameworks.

Validation: optimized arm64 build, eight regression executables, signature verification and plist lint passed. Tests use synthetic calendar data and isolated clipboard/preferences. No live camera or external account write testing was performed. Earlier review follows for historical context; its three-hour calendar scope has since changed to the local day.

---

# Security review — 0.6.3, November 14, 2026

Scope: active Swift source, build scripts, package dependencies, permission declarations, linked libraries, signing configuration, and regression checks. This is a source-level review, not a penetration test, OS/framework CVE audit, or guarantee of absence of vulnerabilities. No third-party Swift package dependencies are declared.

## Findings addressed

- Privacy/data retention: Calendar snapshots remained referenced after Home closed. Closing Home now clears published snapshots, cancels deferred change refreshes, and prevents an in-flight fetch from repopulating the hidden view. EventKit/framework caches and temporary worker results are not securely erased by this change.
- Privacy/data retention: delayed clipboard copy-feedback closures retained the entire copied entry. They now retain only its UUID. Regression checks verify that clearing history also clears cached search results. Swift strings and process memory are not securely erased.
- Permission transparency: the Automation usage description now covers Favorite and Add to Library as well as playback control.

No critical or high-severity exploitable issue was identified in this scoped source review. The items above are privacy hardening rather than demonstrated remote exploits.

## Reviewed protections

- No app network request code, network listener, embedded web view, subprocess/shell execution, dynamic AppleScript construction, or calendar/clipboard logging found in active source. User content is displayed as text, not evaluated.
- Clipboard capture is bounded to 30 entries and 100 KB UTF-8 per entry, with 512-character cached previews. Known sensitive pasteboard markers are excluded. Generation and marker checks reject changes during the read; this is defensive checking, not an atomic read guarantee.
- Calendar reads use EventKit after user authorization. EventKit objects stay on a serial queue; only value snapshots cross to the UI. The app does not call event save/delete methods. Queries cover the upcoming three hours, retaining at most 200 snapshots with bounded titles. Full Calendar permission is required by the platform to read events.
- Music uses fixed ScriptingBridge selectors and a serial queue with event timeouts. Library/favorite writes require user button actions and check the current track identity before acting. A track can still change between the identity read and setter because these are separate Apple events. Notification payloads are not trusted as playback data; notifications only trigger a debounced refresh.
- Shelf accepts file URLs, caps retained entries at 20, and bounds drop-provider loads. It opens files only on a user action. It does not automatically execute dropped files.
- UI histories, artwork thumbnails, pending Music commands, and tab IDs are bounded or validated. Existing regression tests cover clipboard exclusions, byte limits, clearing, timer animation, Music state reconciliation, calendar layout, and tab-order persistence.

## Remaining limits

- The executable is locally ad-hoc signed, without App Sandbox isolation, hardened runtime, or notarization. It runs with the user's normal file permissions subject to macOS privacy controls. Sandboxing requires a deliberate migration of shelf access to security-scoped bookmarks and verification of Music integration.
- Unmarked secrets can enter clipboard history. History can be seen by anyone who can open the panel in the user's unlocked session. Screen sharing/recording can capture visible calendar or clipboard content. No secure memory erasure is provided.
- Calendar access is broader than the three-hour query; macOS grants full event access. The application uses it only for reads. Revoke it in Privacy & Security → Calendars if desired.
- Shelf paths and ordinary settings are stored unencrypted in UserDefaults. Calendar/clipboard content is not persisted by app code. macOS, EventKit, and account providers maintain their own caches and synchronization.
- ImageIO downsamples bounded encoded artwork. The NSImage fallback now draws into a bounded 96-pixel thumbnail without a TIFF intermediate. Source-image decoding still depends on AppKit/ImageIO and can require temporary memory; this does not impose a strict peak-memory bound on pathological source artwork.
- File selection does not establish trust in the selected file. Opening it uses the normal macOS associated application behavior.
- No account-changing Music actions or real calendar/clipboard contents were used for interactive security testing. UI verification was unavailable in this session.

## Validation

Release compilation, code-signature verification, plist validation, dependency/linkage inspection, and the regression suite are run before deploying this update. Tests use synthetic calendar data, an isolated clipboard, and a separate preferences suite.

Results: release build, signature verification, plist validation, and all six regression check groups passed. Linked dependencies resolve to Apple system frameworks/libraries.

## Quick mirror addition — 0.7.0

Camera access is requested only from the Open camera control. Capture uses a serial worker queue, a video device input and an AVCaptureVideoPreviewLayer. No microphone input, photo/movie output, sample-buffer delegate, network path or image persistence is added. Hiding Mirror stops the session and removes device inputs. Sleep/display-sleep also requests stop. In-flight permission and start completions check visibility/revision before updating UI. Stopping is asynchronous; the hardware light may take a moment to turn off while the capture queue finishes. Live camera verification was unavailable.
# Review update — 0.7.18, November 17, 2026

Clipboard capture now checks each pasteboard item's declared types as well as the board-wide types before reading text. A mixed-item copy with a concealed marker on the second item is covered by an isolated regression test. This is defense in depth; unmarked sensitive text can still be captured and the pasteboard read is not atomic.

Reviewed application data entry points, camera/calendar authorization, shelf file opening, Music automation, package dependencies, and release packaging. No high-severity issue identified in that scope. The local build remains ad-hoc signed and unsandboxed. The eight regression groups, strict signature verification and plist lint passed; direct binary dependencies resolved to system paths. This review did not assess OS vulnerabilities or exercise live account writes.

