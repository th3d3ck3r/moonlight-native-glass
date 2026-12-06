"""Turn the current development (U) version into a release, ready to commit.

    python3 scripts/prepare-release.py stable|E

Run by the MoonlightLG Release Builder when you choose to publish a U build,
or by hand. It changes, in this checkout:

- macos-native/Info.plist: the release channel, and the next internal build
  number (every distributed bundle gets a higher CFBundleVersion);
- macos-native/Sources/EngineProtocol.swift: the development fallback channel;
- tests/native/NativeUIScreensTests.swift: the About assertion;
- CHANGELOG.md: a release heading above the development entries;
- docs/RELEASE_<version>.md: release notes, unless they were already written.
  Generated notes list the development builds since the last release; edit
  them before publishing if you want a hand-written summary.

The version numbers themselves do not change (U -> E -> stable keeps them).
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLIST = ROOT / 'macos-native/Info.plist'
PROTOCOL = ROOT / 'macos-native/Sources/EngineProtocol.swift'
UI_TESTS = ROOT / 'tests/native/NativeUIScreensTests.swift'
CHANGELOG = ROOT / 'CHANGELOG.md'
REPO = 'th3d3ck3r/moonlight-native-glass'


def replace_once(path, pattern, replacement):
    text = path.read_text()
    new, count = re.subn(pattern, replacement, text, count=1)
    if count != 1:
        raise SystemExit(f'{path.relative_to(ROOT)}: expected text not found ({pattern})')
    path.write_text(new)


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in {'stable', 'E'}:
        raise SystemExit('usage: prepare-release.py stable|E')
    channel = sys.argv[1]
    plist = PLIST.read_text()
    numeric = re.search(r'<key>MoonlightLGVersion</key><string>([0-9.]+)</string>', plist).group(1)
    current = re.search(r'<key>MoonlightLGReleaseChannel</key><string>(\w+)</string>', plist).group(1)
    build = int(re.search(r'<key>CFBundleVersion</key><string>(\d+)</string>', plist).group(1))
    if current == channel:
        raise SystemExit(f'{numeric} is already on the {channel} channel')
    if current == 'stable':
        raise SystemExit(f'{numeric} is already a stable release; start the next version first')
    old_display = numeric + ('' if current == 'stable' else current)
    display = numeric + ('' if channel == 'stable' else channel)
    build += 1

    replace_once(PLIST, r'(<key>MoonlightLGReleaseChannel</key><string>)\w+(</string>)', rf'\g<1>{channel}\g<2>')
    replace_once(PLIST, r'(<key>CFBundleVersion</key><string>)\d+(</string>)', rf'\g<1>{build}\g<2>')
    text = PROTOCOL.read_text()
    new = text.replace(f'as? String ?? "{current}")', f'as? String ?? "{channel}")')
    new = new.replace(f'MoonlightLGVersion(numeric: "{numeric}", channel: "{current}")', f'MoonlightLGVersion(numeric: "{numeric}", channel: "{channel}")')
    if new == text:
        raise SystemExit('EngineProtocol.swift: development fallback channel not found')
    PROTOCOL.write_text(new)
    replace_once(UI_TESTS, re.escape(f'"{old_display}", "{old_display}"'), f'"{display}", "{display}"')

    # Development entries since the last release (the first heading without a channel letter).
    changelog = CHANGELOG.read_text()
    headings = re.findall(r'^## 🌙 ([0-9.]+)(U|E)? — (.+)$', changelog, flags=re.M)
    entries, previous = [], None
    for version, letter, title in headings:
        if not letter:
            previous = version
            break
        entries.append((version + letter, title))
    kind = 'stable release' if channel == 'stable' else 'experimental pre-release'
    lead = f'## 🌙 {display} — Release\n\n- 🚀 {display} as a {kind}, from {old_display}. Internal build {build}.\n\n'
    CHANGELOG.write_text(changelog.replace('# MoonlightLG changelog\n\n', '# MoonlightLG changelog\n\n' + lead, 1))

    notes = ROOT / f'docs/RELEASE_{numeric}.md'
    if not notes.exists():
        since = f' since {previous}' if previous else ''
        lines = [f'## 🌙 MoonlightLG {display} · Crimson Glass', '']
        lines += [f'- {title} ({version})' for version, title in reversed(entries)] or ['- See the changelog.']
        lines += ['', '### 📦 Downloads', '',
                  'Use the Apple Silicon ZIP on **macOS 15 or later**. The assets include complete corresponding '
                  'source, dependency sources and notices, and SHA-256 checksums.', '',
                  f'{kind.capitalize()} build **{build}**, built locally by the owner from the tagged commit. See the '
                  f'[changelog](https://github.com/{REPO}/blob/main/CHANGELOG.md) for every change{since}.', '']
        notes.write_text('\n'.join(lines))
        print(f'Wrote docs/RELEASE_{numeric}.md from {len(entries)} development entries')
    print(f'{old_display} -> {display}, build {build}')


main()
