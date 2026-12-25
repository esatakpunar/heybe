#!/bin/bash
# Points the site at the packaged version: the update feed and the download
# buttons in both languages. Run it after the GitHub release is up; it checks
# that the download exists. It does not commit, push or publish anything.
set -euo pipefail
cd "$(dirname "$0")/.."
FEED="${1:-build/release/appcast.xml}"
python3 - "$FEED" <<'PY'
import pathlib, re, subprocess, sys
feed = pathlib.Path(sys.argv[1]).read_bytes()
prefix = r'https://github\.com/esatakpunar/heybe/releases/'
found = set(re.findall(r'<enclosure url="(' + prefix + r'download/v([\d.]+)/Heybe-\2\.zip)"', feed.decode()))
if len(found) != 1:
    raise SystemExit('The feed must offer exactly one version')
update, version = found.pop()
# People get the disk image, installed copies the zip.
url = update.removesuffix('.zip') + '.dmg'
for file in (update, url):
    subprocess.run(['curl', '-fsSIL', '--retry', '5', '--retry-all-errors', '--connect-timeout', '10', '-o', '/dev/null', file], check=True)
pages = {}
for page in map(pathlib.Path, ('site/index.html', 'site/tr/index.html')):
    text, count = re.subn(r'(<a class="get" href=")[^"]*(")', lambda m: m[1] + url + m[2], page.read_text())
    if count != 2:
        raise SystemExit(f'{page}: expected two download buttons, found {count}')
    pages[page] = text
for page, text in pages.items():
    page.write_text(text)
pathlib.Path('site/appcast.xml').write_bytes(feed)
print(f'The site offers {version}: {url}')
PY
