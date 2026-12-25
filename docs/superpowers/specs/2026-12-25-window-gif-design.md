# Recording a window as a GIF

Approved by the user on 2026-12-25.

## Why

People asked for GIFs of a window. ⇧⌘5 cannot pick a window by pointing at it, and
macOS makes no GIFs.

## Approaches

1. Convert ⇧⌘5 recordings. No new permission, but no window detection.
2. A separate app. Heybe already has the card, trimming and the history.
3. **Chosen:** Heybe records by itself with ScreenCaptureKit and makes the GIF.

## Behavior

- ⌃⌥S, the menu bar menu or Actions → Record window or area dims the screen. The window
  under the pointer is outlined. A click records it, a drag records an area, a click on
  the empty desktop records the screen. Tab walks through the windows, Return picks, Esc cancels.
  Not ⌃⌥G: Rectangle uses it out of the box.
- A window is recorded alone: nothing in front of it shows, and moving it does not matter.
  An area keeps a thin outline that is not recorded.
- While recording, the menu bar shows a stop sign and the time. A click there or the
  shortcut stops. So do closing the recorded window and ten minutes.
- The recording is saved to the history as an MP4 and shown on the card, with
  Copy GIF, Copy video and Trim. After trimming, the card returns for the shorter video.
- Up to 30 seconds the GIF is made at once and the card shows its size. For a longer
  recording it is made on request.
- Actions → Copy as GIF works for every video in the history, ⇧⌘5 recordings included.

## GIF

15 frames a second, at most 960 pixels wide, endless loop. ImageIO holds every frame
until the end: 300 frames took 1.9 GB. Heybe writes frames one at a time
instead. A frame holds only the pixels that changed; a still picture only lasts longer.

## Permission

Screen Recording, asked for at the first use only. Without it nothing is recorded and
an alert opens the right settings page.

## Files

"Recording <id>.mp4" in Heybe's folder and "GIFs/GIF <item id>.gif". Both belong to the
app, so deleting the item permanently moves them to the Trash. An unfinished recording
stays in the temporary folder. Nothing leaves the Mac.

## Screenshots

Added at the user's request the same day. ⌃⌥A opens the same choice, marked with a camera,
and takes a picture instead: full resolution, clear corners, no shadow, no pointer. It is
saved as "Capture <id>.png" and then treated like a ⇧⌘4 screenshot: copied and shown on the
card, as set in Settings → Sources. macOS can also pick a window with ⇧⌘4 and Space, but
adds the shadow. Only one choice is open at a time.

## Left out

Sound, camera, countdown, hiding parts of a video, shown keystrokes.
