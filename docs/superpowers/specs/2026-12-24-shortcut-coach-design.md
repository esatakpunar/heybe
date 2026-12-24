# Teaching the panel's shortcuts

Approved by the user on 2026-12-24.

## Why

The panel is fastest from the keyboard, but its footer names only a few keys.
People should learn the rest over time, without a tour they would skip.

## Approaches

1. An introduction at first launch. Easily skipped and soon forgotten.
2. Points, streaks or notifications. Out of place in a tool that is open for seconds.
3. **Chosen:** teach a key right after its action was done without it, show the keys
   while ⌘ is held, and keep one list to look things up.

## Behavior

- After an action from the mouse or the Actions list, the footer shows
  "Next time: ⌘P Pin". If the action closes the panel, the tip waits for the
  next opening. Opening from the menu bar teaches the global shortcut.
- One tip per opening. The next key pressed clears it.
- A key is learned after three uses. A tip also gives up after eight showings.
- A key counts only when it does something; a held key counts once.
- The Actions and Edit buttons in the footer show their key already, so clicking
  them brings no tip.
- Holding ⌘ alone for half a second numbers the visible rows and shows the ⌘ keys in
  the footer, until ⌘ is released or the panel closes. The number stands where the
  date was, so titles do not move.
- Actions → Panel shortcuts replaces the rows with the full list and a check mark on
  learned keys. While it shows, no key acts on the hidden rows; Esc or typing leaves it.
- Settings → Keyboard shortcuts → Teach shortcuts turns off tips, counting and the
  ⌘ display. It starts on.

## Data

Two dictionaries in the preferences: uses (up to three) and showings per key. No
times, no content, nothing sent.

## Left out

Library and preview keys. They can be remapped, and Settings lists them.
