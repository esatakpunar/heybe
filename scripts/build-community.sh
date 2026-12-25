#!/bin/bash
# Builds Heybe. scripts/package-release.sh uses it for downloads.
# Without a certificate the app is ad-hoc signed and has no updates.
# HEYBE_SIGNED=1 signs with Heybe's Developer ID certificate from the Keychain and turns
# in-app updates on; macOS then keeps the app's permissions between versions.
# HEYBE_ARCHS="arm64 x86_64" builds a universal app; HEYBE_APP sets the output.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${1:-release}"
case "$CONFIG" in debug|release) ;; *) echo "Usage: bash scripts/build-community.sh [debug|release]" >&2; exit 2 ;; esac
case "${CLIPBOARDLINE_BUNDLE_MODELS:-0}" in 0|1) ;; *) echo "CLIPBOARDLINE_BUNDLE_MODELS must be 0 or 1" >&2; exit 2 ;; esac
SIGNED="${HEYBE_SIGNED:-0}"
case "$SIGNED" in 0|1) ;; *) echo "HEYBE_SIGNED must be 0 or 1" >&2; exit 2 ;; esac
# The certificate's fingerprint and the team are public. macOS ties the app's
# permissions to the team, so another certificate must not be used by accident.
CERTIFICATE=988449FEF6C9318C7D043F5FD483127C9A343A3B
TEAM=ZJUV6ZYP44
IDENTITY=-
SIGNING=(--options 0 --timestamp=none)
if [ "$SIGNED" = 1 ]; then
  security find-identity -p codesigning | grep -q "$CERTIFICATE" || { echo "Heybe's signing certificate is not in the Keychain" >&2; exit 1; }
  IDENTITY="$CERTIFICATE"
  # Apple notarizes only the hardened runtime with a trusted timestamp.
  SIGNING=(--options runtime --timestamp)
fi
test -f Sources/Tendedero/main.swift || { echo "Run from a complete Heybe source checkout" >&2; exit 1; }
OUT="$ROOT/.build/community"
APP="${HEYBE_APP:-$ROOT/build/Heybe.app}"
FRAMEWORK="$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
mkdir -p "$OUT/Sources" "$OUT/ModuleCache" "$(dirname "$APP")"
if [ -L "$APP" ] || [ -L "$OUT/Sources" ]; then
  echo "Refusing a symbolic-link development output" >&2; exit 1
fi
rm -rf "$OUT/Sources"
mkdir -p "$OUT/Sources"
swift package resolve
test -d "$FRAMEWORK" || { echo "The pinned Sparkle 2.10.0 framework is missing" >&2; exit 1; }
SDK="${SDKROOT:-$(xcrun --show-sdk-path)}"
ARCHS="${HEYBE_ARCHS:-$(uname -m)}"
for ARCH in $ARCHS; do
  case "$ARCH" in arm64|x86_64) ;; *) echo "Unsupported build architecture" >&2; exit 1 ;; esac
done
VERSION="$(cat VERSION)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION must be major.minor.patch" >&2; exit 1; }
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

python3 - "$ROOT" "$OUT" <<'PY'
import pathlib, sys
root, out = map(pathlib.Path, sys.argv[1:])
for source in sorted((root / 'Sources/Tendedero').glob('*.swift')):
    text = source.read_text()
    if source.name == 'Inbox.swift':
        previous = '"Tendedero/Screenshots"'
        if text.count(previous) != 1:
            raise SystemExit('Review the development-only storage namespace before building')
        text = text.replace(previous, '"Heybe/Screenshots"')
    if source.name == 'LinkMetadataService.swift':
        previous = 'UserDefaults.standard.object(forKey: "linkMetadataEnabled") as? Bool ?? true'
        if text.count(previous) != 1:
            raise SystemExit('Review the development-only link-preview default before building')
        text = text.replace(previous, 'UserDefaults.standard.object(forKey: "linkMetadataEnabled") as? Bool ?? false')
    text = text.replace('Tendedero', 'Heybe')
    text = text.replace('"local.clipboardline.recovery"', '"io.github.esatakpunar.heybe.recovery"')
    (out / 'Sources' / source.name).write_text(text)
PY
OPT=(-O)
if [ "$CONFIG" = debug ]; then OPT=(-Onone -g); fi
BINARIES=()
for ARCH in $ARCHS; do
swiftc "${OPT[@]}" -swift-version 5 -sdk "$SDK" -target "$ARCH-apple-macosx14.0" \
  -file-prefix-map "$ROOT=." -module-cache-path "$OUT/ModuleCache" \
  -F "$(dirname "$FRAMEWORK")" -framework Sparkle \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  "$OUT"/Sources/*.swift -o "$OUT/Heybe-$ARCH"
BINARIES+=("$OUT/Heybe-$ARCH")
done
lipo -create "${BINARIES[@]}" -output "$OUT/Heybe"

# Refuse an unrelated target. The builder never installs or launches anything.
if [ -e "$APP" ]; then
  python3 - "$APP" <<'PY'
import pathlib, plistlib, sys
app = pathlib.Path(sys.argv[1])
if app.is_symlink() or not app.is_dir():
    raise SystemExit('The development output is not a normal application directory')
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
# local.heybe was the identifier before the first release.
if info.get('CFBundleIdentifier') not in ('io.github.esatakpunar.heybe', 'local.heybe'):
    raise SystemExit('Refusing to replace a different application')
PY
fi
STAGE="$OUT/Heybe.app"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources" "$STAGE/Contents/Frameworks"
cp "$OUT/Heybe" "$STAGE/Contents/MacOS/Heybe"
ditto "$FRAMEWORK" "$STAGE/Contents/Frameworks/Sparkle.framework"
cp "$ROOT/.build/artifacts/sparkle/Sparkle/LICENSE" "$STAGE/Contents/Resources/LICENSE-Sparkle.txt"
cp "$ROOT/LICENSE" "$STAGE/Contents/Resources/LICENSE.txt"
for document in THIRD_PARTY_NOTICES.md PRIVACY.md SECURITY.md; do
  if [ -f "$ROOT/$document" ]; then cp "$ROOT/$document" "$STAGE/Contents/Resources/$document"; fi
done

swiftc -sdk "$SDK" -file-prefix-map "$ROOT=." -parse-as-library \
  Sources/Tendedero/HeybeIcon.swift scripts/make-app-icon.swift -o "$OUT/make-icon"
"$OUT/make-icon" "$OUT/icon.png"
sips -z 512 512 "$OUT/icon.png" --out "$OUT/icon512.png" >/dev/null
python3 - "$ROOT" "$OUT" "$STAGE" "$VERSION" "$BUILD" "$SIGNED" <<'PY'
import pathlib, plistlib, re, struct, sys
root, out, app = map(pathlib.Path, sys.argv[1:4])
version, build, signed = sys.argv[4:]
records = []
for kind, path in [(b'ic09', out / 'icon512.png'), (b'ic10', out / 'icon.png')]:
    data = path.read_bytes()
    records.append(kind + struct.pack('>I', len(data) + 8) + data)
body = b''.join(records)
(app / 'Contents/Resources/Heybe.icns').write_bytes(b'icns' + struct.pack('>I', len(body) + 8) + body)
languages = []
for folder in sorted((root / 'Sources/Tendedero/Resources').glob('*.lproj')):
    languages.append(folder.stem)
    destination = app / 'Contents/Resources' / folder.name
    destination.mkdir()
    (destination / 'Localizable.strings').write_text((folder / 'Localizable.strings').read_text().replace('Tendedero', 'Heybe'))
info = {
    'CFBundleName': 'Heybe', 'CFBundleDisplayName': 'Heybe',
    'CFBundleIdentifier': 'io.github.esatakpunar.heybe', 'CFBundleExecutable': 'Heybe',
    'CFBundleIconFile': 'Heybe', 'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': version, 'CFBundleVersion': build,
    'CFBundleDevelopmentRegion': 'en', 'CFBundleLocalizations': languages,
    'LSMinimumSystemVersion': '14.0', 'LSUIElement': True, 'NSHighResolutionCapable': True,
    'SUEnableAutomaticChecks': False, 'SUAutomaticallyUpdate': False, 'SUAllowsAutomaticUpdates': False,
    'UTExportedTypeDeclarations': [{'UTTypeIdentifier': 'local.clipboardline.library-id',
        'UTTypeConformsTo': ['public.data'], 'UTTypeDescription': 'Library item identifier'}],
    'NSDesktopFolderUsageDescription': 'Heybe watches the screenshot folder you choose.',
    'NSDocumentsFolderUsageDescription': 'Heybe watches only image folders you choose.',
    'NSDownloadsFolderUsageDescription': 'Heybe watches only image folders you choose.'
}
# Only a signed build gets the update feed: an ad-hoc copy could not prove that
# an update comes from the same source. The app rejects any other feed or key.
if signed == '1':
    channel = (root / 'Sources/Tendedero/PublicUpdateChannel.swift').read_text()
    def constant(name):
        return re.search(r'static let ' + name + r' = "([^"]+)"', channel).group(1)
    info.update({
        'ClipboardLinePublicUpdateRepository': constant('repository'),
        'SUFeedURL': constant('feed'), 'SUPublicEDKey': constant('publicKey'),
        'SURequireSignedFeed': True, 'SUVerifyUpdateBeforeExtraction': True,
        'SUSignedFeedFailureExpirationInterval': 0, 'SUEnableSystemProfiling': False,
        'SUScheduledCheckInterval': 3600})
for key in ('CFBundleShortVersionString', 'CFBundleVersion'):
    if not isinstance(info[key], str) or not info[key]:
        raise SystemExit(key + ' must be a nonempty string')
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
PY
if [ "${CLIPBOARDLINE_BUNDLE_MODELS:-0}" = 1 ]; then
  bash scripts/bundle-search-models.sh "$STAGE"
fi

# scripts/package-release.sh has Apple notarize the signed app.
EMBEDDED="$STAGE/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign --force --sign "$IDENTITY" "${SIGNING[@]}" "$EMBEDDED/XPCServices/Installer.xpc"
codesign --force --sign "$IDENTITY" "${SIGNING[@]}" --preserve-metadata=entitlements "$EMBEDDED/XPCServices/Downloader.xpc"
codesign --force --sign "$IDENTITY" "${SIGNING[@]}" "$EMBEDDED/Autoupdate"
codesign --force --sign "$IDENTITY" "${SIGNING[@]}" "$EMBEDDED/Updater.app"
codesign --force --sign "$IDENTITY" "${SIGNING[@]}" "$STAGE/Contents/Frameworks/Sparkle.framework"
codesign --force --sign "$IDENTITY" "${SIGNING[@]}" "$STAGE"
codesign --verify --deep --strict "$STAGE"
if [ -d "$APP" ]; then rm -rf "$APP"; fi
ditto "$STAGE" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built: $APP"
if [ "$SIGNED" = 1 ]; then
  codesign --verify -R="identifier \"io.github.esatakpunar.heybe\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$APP"
  echo "Heybe $VERSION ($BUILD), $ARCHS. Signed, in-app updates on. Not installed or launched."
else
  echo "Heybe $VERSION ($BUILD), $ARCHS. Ad-hoc signed, no updates. Not installed or launched."
fi
