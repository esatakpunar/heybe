# Screenshot card

Approved by the user on 2026-12-24.

## Why

With "Handle screenshots" on, Heybe turns the macOS floating thumbnail off,
because macOS writes the file only after that thumbnail goes away. The user then
loses the quick way to paste, edit or drag a screenshot they just took.

## Approaches

1. Turn the macOS thumbnail back on. Easy, but the image reaches the history
   seconds late and editing happens in Apple's tool.
2. Only copy the screenshot automatically. No preview and no quick editing.
3. **Chosen:** Heybe's own card in the bottom right corner, plus automatic copying.

## Behavior

- A screenshot enters the history at once, is copied and shows a card on the
  screen under the pointer. The card never takes the keyboard.
- Clicking the image or Edit opens the existing editor. Saved edits are copied
  too when automatic copying is on.
- Copy text puts the recognized text on the clipboard.
- The image can be dragged into other apps; a completed drop closes the card.
- The card leaves after 6 seconds, but not while the pointer is over it or a drag is
  running. Closing it keeps the image in the history.
- A newer screenshot replaces the card.
- A screen recording shows a card with Copy only and is never copied by itself.
  Clicking it opens Quick Look.
- Settings, Sources, Screenshots has "Show a preview card" and "Copy
  automatically". Both start on and apply only while "Handle screenshots" is on.
- Copied images and images from watched folders show no card.
- Taking a screenshot never saves unfinished edits in an open editor.
