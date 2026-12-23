# Protected items: design

Status: approved 2026-12-23 with recovery code (option A). Target: 0.4.0.

## Why

Some text is pasted often but should not sit readable in the history: an API
key, a server password, a licence code. Protected items keep it encrypted and
ask for Touch ID or the Mac password before use. This is not a password
manager: no website logins, autofill, browser extension or sync.

## What the user gets

- **Hide…** in Actions, for one text or link. It asks for a name, encrypts the
  content and removes the readable original from Heybe. Nothing is hidden
  automatically.
- The panel and Library show the name, a lock and `••••••`. Search finds the
  name, never the content. Protected items do not expire.
- Paste, copy and show each ask for Touch ID or the Mac password, every time.
- A copy is marked as concealed, so Heybe and other well-behaved clipboard apps
  skip it. It is cleared after 30 seconds unless something newer was copied.
- A shown item is hidden again when its window closes or loses focus.
- Rename, delete, and "Stop hiding", which returns it to the normal history
  after authentication.

First version: text and links only, no images, no editing of the content.

## How it is protected

Probed on 2026-12-23 with an ad-hoc and with Heybe's own signature:

| Approach | Result |
|---|---|
| Keychain item that needs the user | Refused, `-34018`: needs an Apple developer entitlement |
| Secure Enclave key that needs the user | Works; opening without the user is refused |
| App only asks for Touch ID, key stored normally | Works, but the check could be bypassed. Rejected |

Chosen: a Secure Enclave P-256 key with `.userPresence`. Each item is encrypted
with AES-GCM under a key agreed with its public half (HKDF-SHA256), with the
item's identifier authenticated. Hiding needs no prompt; opening needs the
user, enforced by the hardware rather than by Heybe. The key does not depend on
the app's signature, so updates do not affect it.

Encrypted items live in their own file with owner-only access, not in the
library database. Macs without a Secure Enclave do not offer the feature.

Hiding writes and re-reads the encrypted file before it deletes the original,
then removes the original from the items, search index and write-ahead log with
SQLite secure deletion.

## Recovery (decided: A)

The key cannot leave this Mac's chip. After moving to a new Mac or erasing this
one, the encrypted file alone cannot be opened.

- **A. Recovery code (recommended).** Shown once, when the first item is
  hidden. Items are also encrypted to a key derived from this random code;
  Heybe does not keep the code. Whoever has both the code and the file can open
  the items.
- **B. No recovery.** Simpler, with a clear warning to keep the original
  elsewhere.

## Limits to state in the app and in PRIVACY.md

- Copies made before hiding can remain in Time Machine or other backups, in
  other clipboard apps, and in unused disk blocks.
- The app that receives a paste can read it, and so can any program that reads
  the clipboard before it is cleared.
- Names are not encrypted.

## Proof before release

Tests: the content is absent from every library file after hiding; a failed
write keeps the original; altered or swapped entries are refused; a cancelled
prompt reveals nothing; clearing does not touch a newer copy; the recovery code
opens the items without this Mac's key. The prompt itself, and pasting into
another app after it, need a try-out on a real Mac: the prompt takes focus, and
direct paste must still find the original text field.

## Never give the security chip a damaged key

On 2026-12-23 a measurement that passed deliberately altered keys to the Secure
Enclave ended in a `SEP Panic` and restarted the Mac. The vault therefore stores
a digest of the key, its public half and this Mac's identity, and checks it
before every use. On a mismatch the chip is not touched and the recovery code is
needed. Test damaged and foreign keys only with `SyntheticVaultKeys`, never with
the real chip.
