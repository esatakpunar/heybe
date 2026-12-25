# Heybe

This repository is an independent fork of `orkunisitmak/clipboardline`. On the
Mac it replaces the hanging shelves with one centered list panel. Design:
`docs/superpowers/specs/2026-12-23-minimal-panel-design.md`.

## Platform

Heybe is a Mac app only. The original's Windows edition was removed on
2026-12-23 and stays in the git history. When taking a change from the original,
leave its Windows half out.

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
`bash scripts/package-release.sh`. It signs with the project's
Developer ID certificate (team `ZJUV6ZYP44`) and Heybe's update key, and has
Apple notarize the result with the Keychain login `heybe`. Never print, export or
replace the key: installed copies accept only updates signed with it. Keep the
team: macOS ties the app's permissions to it. Publishing needs the user's request: first
the GitHub release with the disk image, the zip and both checksums, then `bash scripts/update-site-release.sh`,
which puts the update feed and the download links into `site/`, on `main`, and
`bash scripts/update-tap.sh` for the Homebrew cask in `esatakpunar/homebrew-heybe`. Installed copies offer the update from then on.

## Checks

Run before every commit that changes behavior:

- `bash scripts/test-fast.sh` (or `swift test`)
- `swift scripts/check-strings.swift`: every `L("…")` key exists in all nine
  catalogs and no key is unused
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
