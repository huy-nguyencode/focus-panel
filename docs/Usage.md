# Daily use

Open **Focus Panel.app** from the project folder. It runs as a menu-bar accessory without a Dock icon. When idle, hover over the physical notch to open the hidden panel. Active music and timers show compact indicators. Pin keeps it open; Collapse closes it. Click and drag any navigation icon left or right to rearrange the views. Icons move as you drag, and the order is remembered between app launches. Reordering preserves the selected view.

## Home and Calendar

Home opens by default and shows today's date. Click **Connect Calendar** to allow access. macOS requests full calendar access because that permission is needed to read events; the panel only reads your schedule.

The line under the date shows the current or next meeting. The timeline covers today, midnight to midnight, and opens near the current time; overlapping events use separate columns. Calendar colors identify event blocks. All-day events appear beside the weekday. Click an event for its time, location and calendar; use Open Calendar there, or the calendar icon, to open Apple Calendar. The hub reads calendars synchronized to this Mac, including iCloud and other configured accounts. It does not require the Calendar app to be open.

While Home is visible it refreshes every 30 seconds and after Calendar database changes. If access is denied, enable Focus Panel under System Settings → Privacy & Security → Calendars, then reopen Home. Calendar data stays in memory.

## Other tabs

- Focus: choose 15 min, 30 min, 1 hour, or Custom. Start/pause is beside the countdown; Reset appears once a session starts, followed by Undo for six seconds. Active timer state survives app restarts.
- Shelf: drag a file over the island to reveal the shelf, then drop it. Originals stay where they are. Open, reveal in Finder, drag out, or remove an item.
- Music: connect Apple Music and allow the Automation prompt. Star toggles Favorite; plus requests Add to Library. A checkmark means the song is in your Music library, including songs added outside this panel. Library status is checked while Music is visible; the plus is disabled while status is unknown. Some stream/radio tracks may reject these actions. Drag the seek slider and release to jump.
- Clipboard: new copied text is captured automatically. Click an entry to copy it back; pin up to 10 to keep them on top. Clear keeps pinned copies and offers Undo for six seconds; cleared text stays in memory until then. History is memory-only and clears when the app quits. Content marked as concealed/private is skipped; unmarked copied secrets can still enter history.

The compact island shows both the timer and music indicator when active. Its transition ribbon briefly sits below the camera cutout. Timing uses a five-second estimated lead-in and is not an exact AutoMix signal.

## Launch at login

Optionally add Focus Panel.app under System Settings → General → Login Items & Extensions → Open at Login. This has not been enabled automatically. Keep the app in its current location.

## Rebuild

Only needed when modifying source: quit the app, run `zsh scripts/build.sh` from the project root, then reopen Focus Panel.app. Build caches are disposable.

## Quick mirror

Choose the camera icon (Mirror) and click Open camera to grant camera permission on first use. The live preview is mirrored for checking your appearance. It uses only video preview, without taking photos, saving video, or capturing microphone audio. Once access is granted, opening Mirror starts the camera automatically. Switch tabs, collapse the island, choose Turn off, or sleep the display to stop it. After sleep, reopen Mirror or press Open camera to resume. The Mirror icon can be dragged to any position like the other views.
