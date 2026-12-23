# Heybe

This repository is an independent fork of `orkunisitmak/clipboardline`. On the
Mac it replaces the hanging shelves with one centered list panel. Design:
`docs/superpowers/specs/2026-12-23-minimal-panel-design.md`.

## Platforms

The fork is Mac-first. `windows/` is the original Windows edition and stays
unchanged until it gets its own design. A Mac feature does not need a Windows
counterpart. The Windows workflow on GitHub runs only when started by hand.

`contracts/shelf-behavior.json` describes the original shelves. Its Mac half is
retired: only the Windows suite still executes it. Do not edit it to match the
panel. `windows/locales.js` is frozen too; the Mac catalogs no longer generate it.

## Website

`site/` is the static English and Turkish website; `.github/workflows/pages.yml`
publishes it from `main`. Keep both languages in step, and load nothing from
other servers. `docs/` holds project documents and is not published.

## Delivery

Never push to, or open a pull request against, `orkunisitmak/clipboardline`
unless the user explicitly asks. Work on a branch; push only to the user's own
fork and only when asked. Do not publish releases, change the signed update
feeds or reuse the original's release identity.

To prepare a Heybe release: raise `VERSION`, commit, run
`bash scripts/package-release.sh`. It signs with Heybe's own certificate and
update key from the Keychain; never print, export or replace either one, since
installed copies accept only these. Publishing needs the user's request: first
the GitHub release with the zip, then `build/release/appcast.xml` as
`site/appcast.xml` on `main`. Installed copies offer the update from then on.
`release-version.json` is the original's shared version; leave it alone.

## Checks

Run before every commit that changes behavior:

- `bash scripts/test-fast.sh` (or `swift test`)
- `swift scripts/check-strings.swift`: every `L("…")` key exists in all nine
  catalogs and no key is unused
- `python3 scripts/test-cross-platform-parity.py`
- `python3 scripts/check-release-version.py --require-windows`
- `python3 scripts/audit-public.py` and `python3 scripts/check-secrets.py`

No source-text or implementation-mirroring checks as behavioral proof.

## Boundaries

- Try the app with `bash scripts/build-community.sh`: separate identity and
  storage, no updates (`HEYBE_SIGNED=1` signs it and turns them on). Quit the original first; both can manage the macOS
  screenshot setting. The bundle identifier is `io.github.esatakpunar.heybe`;
  changing it loses preferences and permissions.
- Keep `LICENSE`, `THIRD_PARTY_NOTICES.md` and the attribution in the READMEs.
  Do not use the Tendedero or ClipBoardLine name or icon for this app. The app
  and menu bar icons share one shape in `Sources/Tendedero/HeybeIcon.swift`.
- The app is called Heybe everywhere the user sees it. Internal module, queue,
  update-channel and test names keep their inherited spelling on purpose.
- Image and text capture stay off by default.
- Community builds contain no private release identity, client credentials or
  signing keys. Never commit private history, real clipboard content,
  preferences, validation artifacts or backups.
