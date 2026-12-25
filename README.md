# Heybe

**A quiet, keyboard-first place for everything you copy.**

*Heybe* is Turkish for a saddlebag: what you pick up along the way goes in, and you take it out when you need it.

Press a shortcut, type a few letters, press Return. Copied text, links and images live in one searchable list in the middle of your screen, and a local Library keeps what matters.

[Türkçe README](README.tr.md)

> This is an independent fork of [ClipBoardLine](https://github.com/orkunisitmak/clipboardline). It is a Mac app and replaces the hanging shelves with one centered list panel. The capture, storage, Library, preview and markup features come from the original.

It uses Swift, AppKit, SwiftUI, Vision and Core ML, and needs macOS 14 or later on Apple silicon or Intel. [Download it](#install) or [build it from source](#build-and-test-from-source).

## Install

1. Download `Heybe-<version>.dmg` from [the website](https://esatakpunar.github.io/heybe/) or [Releases](https://github.com/esatakpunar/heybe/releases), open it and drag Heybe onto Applications. If you open Heybe from the download instead, it offers to move itself.
2. Open Heybe and confirm that you want to open an app from the internet. From 0.10.0 on, releases are signed with an Apple Developer ID and checked by Apple.

Or install it with [Homebrew](https://brew.sh):

```
brew install --cask esatakpunar/heybe/heybe
```

Heybe then shows the two macOS permissions it can use, Accessibility for pasting and Screen Recording for screenshots and GIFs. Both are optional, and Settings → General → Permissions shows them again.

**Updates.** From 0.2.0 on, Heybe tells you about a new version and installs it when you choose Update. Your history and settings stay. Updating to 0.10.0 changes the signature, so macOS asks for the permissions once more; Heybe shows you where. Versions 0.1.0 and 0.1.1 cannot update themselves: replace them by hand once and allow Accessibility again. Checks contact this project's website, hosted by GitHub; you can turn them off in Settings → Updates.

## Your first five minutes

1. **Open it.** Heybe lives in the menu bar and has no Dock icon.
2. **Choose what to collect.** Image and text capture start off, so only copied links are collected at first. Turn the others on from the empty panel or in Settings → Sources.
3. **Press ⌃⌥V.** The panel opens over any app, also in full screen, with the cursor in the search field and the newest item selected.
4. **Press Return.** The selected item is copied, the panel closes and your previous app has the keyboard again.
5. **Keep the useful things.** ⌘P pins an item. Pinned, tagged and filed items stay when the normal history expires.

## The panel

- One list for text, links and images, newest first. Copying something again elsewhere moves it back to the top; copying from the panel does not reorder it.
- Search looks through text, links, titles, notes, tags and the text recognized inside images.
- Tab switches between All, Images, Text and Links.
- Click selects, double-click copies and closes, ⌘-click adds to the selection, and rows can be dragged into other apps.
- Clicking elsewhere or pressing the shortcut again closes it. New copies never open it.

| Key | Action |
| --- | --- |
| `⌃⌥V` | Open or close the panel from any app (can be changed in Settings) |
| `⌃⌥A` | Take a picture of a window or area (can be changed or turned off in Settings) |
| `⌃⌥S` / `⌃⌥W` | Record a window or area as a GIF / video; press again to stop and copy it (can be changed or turned off in Settings) |
| Typing | Search |
| `↑ / ↓` | Previous / next row |
| `⇧↑ / ⇧↓` | Extend the selection |
| `Tab / ⇧Tab` | Next / previous filter |
| `Return` | Copy and close |
| `⌘C` | Copy and keep the panel open |
| `⌘Return` | Paste into the previous app (needs the Accessibility permission) |
| `⇧⌘Return` | Paste the text inside the selected image |
| `⌘1`–`⌘9` | Copy that visible row and close |
| `Space` | Preview, while the search field is empty |
| `⌘E` | Edit the selected image or text |
| `⌘Y` | Preview at any time |
| `⌘P` | Pin or unpin |
| `⇧⌘F` | Show pinned items only |
| `⌘⌫` | Remove from the list |
| `⌘Z` | Undo the last removal, while the search field is empty |
| `⌘L / ⌘, / ⌘K` | Library / Settings / all other actions |
| `Esc` | Clear the search, then close |

Heybe teaches these keys while you work. After you do something with the mouse or the Actions list, the bottom of the panel names its key, and stops once you have used the key three times. Hold `⌘` to see the keys and the row numbers, or choose `⌘K` → Panel shortcuts for the whole list. Turn this off in Settings → Keyboard shortcuts → Teach shortcuts.

Panel keys are fixed. Library and preview keys can be changed or turned off in Settings → Keyboard shortcuts.

## Library, previews and editing

- **Library.** A normal window with grid and list views, folders, tags, notes and an inspector that saves as you type. Search can also find images by what they show, on the device, when the optional models are bundled.
- **Previews.** Images zoom from 100% to 400%, text can be edited in place and links show their title and picture. The arrow keys follow the filtered list you came from.
- **Markup and crop.** Press ⌘E on an image: pen, marker, shapes, arrows, text and pixelate. Originals and editable marks are kept.
- **Text in images.** Open an image with Space and drag over its text to select it, for example only a link. ⌘C copies the selection, which also joins the list when its source (text or links) is on, and ⌘Return pastes it.
- **Pixelate.** Turns part of an image into large blocks. The copied, pasted or exported image no longer contains what was there; the original stays in Heybe on your Mac. For passwords, a filled rectangle is safer still, because blocks keep the average colors.
- **Screenshots.** With "Handle screenshots" on, a new screenshot is copied at once and shown on a small card in the corner: edit it, copy its text or drag it into an app. The card and the automatic copy can each be turned off in Settings → Sources.
- **Screenshot of a window or area.** Press ⌃⌥A and click a window, drag an area, or click the empty desktop for the whole screen. A window is pictured alone, without the windows in front of it, its shadow or the pointer. The picture is copied and shown on the same card.
- **Record a window or area.** Press ⌃⌥S for a GIF or ⌃⌥W for a video, and click a window, drag an area, or click the empty desktop for the whole screen. Other windows in front of a chosen window are not recorded. Press the shortcut again, or click the time in the menu bar, to stop; ten minutes is the limit. The GIF or video is copied, so ⌘V pastes it; a long GIF needs a moment first, and the card tells when it is ready. The recording has no sound and joins the list, and the card also offers the other format and trimming. "Copy automatically" in Settings → Sources turns the copying off. macOS asks for the Screen Recording permission the first time.
- **Screen recordings.** MP4 and MOV files can be previewed, trimmed and copied as a GIF: ⌘K → Copy as GIF.
- **History.** Text, images and links each have their own retention of 1, 3, 7, 15 or 30 days. Copying the same text again refreshes its entry instead of adding another.
- **Recovery.** Items removed from the list can be brought back with ⌘Z. Items in the Library's Trash can be restored until you delete them for good.

### Default keys in the Library and previews

| Key | Action |
| --- | --- |
| `P` / `⇧P` / `⌥P` | Pin / pin to a folder / name and pin |
| `⇧⌘T` | Add a tag |
| `F` | Pinned items only |
| `⌘F` | Search the Library |
| `⌘0`–`⌘3` | All / images / text / links in the Library |
| `Space` / `Esc` | Open or close / close the preview |
| `E` | Edit text |
| `M` / `C` | Mark up / crop an image |
| `⇧⌘C` | Copy the text recognized in an image |
| `⌘O` | Open a link in the browser |
| `⇧⌘E` | Export copies |

While marking up: `V` select, `B` pen, `H` marker, `R` rectangle, `O` ellipse, `A` arrow, `D` line, `T` text, `X` pixelate, `⌘Z / ⇧⌘Z` undo and redo, `⌘S` save.

## Local collection. Explicit connections.

- **Stored on your device.** History, folders, tags, notes, thumbnails and search indexes stay local. There is no cloud sync. Apart from protected items they are not encrypted by Heybe, and this is not a password manager; choose what you copy and keep.
- **Image and text capture are opt-in.** Turning one on skips what is already on the clipboard. Copies marked as concealed or transient are skipped, and a copy that is only a payment card number or an IBAN is never saved.
- **You decide where it looks.** Exclude apps such as your bank or password manager in Settings → Sources, or pause the clipboard for an hour from the menu bar. What you copy meanwhile is not added later.
- **Protected items.** Choose **Hide content…** in Actions for an API key or a server password. Heybe encrypts it with this Mac's security chip and shows only the name; showing, copying or pasting it asks for Touch ID or your Mac password. Keep the recovery code: it is the only way in after you change or erase your Mac. Text and links only, on Macs with a Secure Enclave.
- **Text recognition and visual search run on the device.**
- **Link details are optional network access.** When enabled, the app contacts the linked website or YouTube for a title and picture. Local addresses and links with known secret parameters are excluded.
- **Pasting has its own permission.** ⌘Return checks the original text field and refuses secure or changed targets. Copying needs no permission.
- **Your own files are kept.** Removing an item never deletes an original image outside the app's folder.

## Build and test from source

You need Xcode with a macOS SDK, and Python 3.

```sh
swift package resolve
swift test
# Or the same suite with test classes in parallel:
bash scripts/test-fast.sh
bash scripts/build-community.sh
# Optional offline image search models:
CLIPBOARDLINE_BUNDLE_MODELS=1 bash scripts/build-community.sh
# Optional isolated app with synthetic data, for interface checks:
bash scripts/build-ui-tests.sh
```

`build-community.sh` creates `build/Heybe.app`. It has its own identity (`io.github.esatakpunar.heybe`), its own storage and no in-app updates, so it does not touch ClipBoardLine's history. Both can manage the same macOS screenshot setting, so quit ClipBoardLine before trying Heybe.

## Credits

Heybe is based on [ClipBoardLine](https://github.com/orkunisitmak/clipboardline), which is itself a modified fork of [Tendedero](https://github.com/alejandrobujan/tendedero) by Alejandro Buján. Their copyright and contributor acknowledgements remain, and neither project endorses this fork.

- [MIT License](LICENSE)
- [Third-party notices](THIRD_PARTY_NOTICES.md)
- [Sparkle](https://sparkle-project.org/)
- [Apple MobileCLIP](https://github.com/apple-aiml-research/ml-mobileclip)
