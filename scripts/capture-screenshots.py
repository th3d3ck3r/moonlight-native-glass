#!/usr/bin/env python3
"""Capture MoonlightLG's screens as PNG files, with no Xcode and no live host.

Usage: python3 scripts/capture-screenshots.py [MoonlightLG.app] [output folder]
Defaults: build/native-arm64/MoonlightLG.app and build/screenshots.
       python3 scripts/capture-screenshots.py --check  (Screen Recording permission only)

Each screen opens the app in its design preview (sample computers and games,
the settings fixture used by the UI tests, nothing sent to a real host) and
captures only that window. Terminal needs Screen Recording permission once:
System Settings → Privacy & Security → Screen & System Audio Recording.
The design preview reads your Crimson Glass/accent choices, and the Recordings
screen lists your own recordings folder.
"""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / 'tests/native/preview-settings.json'

# name → (arguments, what to capture, seconds to settle)
#   window: the app's frontmost window   sheet: the library window with its sheet
SCREENS = [
    ('main-dark', ['--dark'], 'window', 3),
    ('main-light', ['--light'], 'window', 3),
    ('main-compact', ['--dark', '--compact'], 'window', 3),
    ('recordings', ['--dark', '--preview-screen=recordings'], 'window', 4),
    ('connection', ['--dark', '--preview-screen=connection-orbit'], 'window', 4),
    ('native-startup-warp', ['--dark', '--boot-preview'], 'window', 1.5),
    ('add', ['--dark', '--preview-screen=add'], 'sheet', 3),
    ('pair', ['--dark', '--preview-screen=pair'], 'sheet', 3),
    ('details', ['--dark', '--preview-screen=details'], 'sheet', 3),
    *[('settings-' + pane, ['--dark', '--preview-screen=settings-' + pane], 'window', 3)
      for pane in ['appearance', 'games', 'video', 'audio', 'input', 'network', 'overlay',
                   'shortcuts', 'recording', 'library', 'advanced']],
    ('about-dark', ['--dark', '--preview-screen=about'], 'window', 3),
]

# Lists the app's on-screen windows front to back, and checks permission.
WINDOWS_SWIFT = r'''
import CoreGraphics
import Foundation
let arguments = CommandLine.arguments
if arguments.count > 1 && arguments[1] == "--permission" {
    if CGPreflightScreenCaptureAccess() { exit(0) }
    _ = CGRequestScreenCaptureAccess()
    exit(1)
}
let pid = Int32(arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
var windows: [[String: Any]] = []
for info in list where (info[kCGWindowOwnerPID as String] as? Int32) == pid && (info[kCGWindowLayer as String] as? Int) == 0 {
    guard let bounds = info[kCGWindowBounds as String] as? [String: Double], let id = info[kCGWindowNumber as String] as? Int,
          (bounds["Width"] ?? 0) >= 200, (bounds["Height"] ?? 0) >= 150 else { continue }
    windows.append(["id": id, "x": bounds["X"]!, "y": bounds["Y"]!, "w": bounds["Width"]!, "h": bounds["Height"]!])
}
print(String(data: try! JSONSerialization.data(withJSONObject: windows), encoding: .utf8)!)
'''


def windows_tool():
    tools = ROOT / 'build/screenshot-tools'
    tools.mkdir(parents=True, exist_ok=True)
    source = tools / 'windows.swift'
    binary = tools / ('windows-' + hashlib.sha256(WINDOWS_SWIFT.encode()).hexdigest()[:12])
    if not binary.exists():
        source.write_text(WINDOWS_SWIFT)
        subprocess.run(['xcrun', 'swiftc', '-O', str(source), '-o', str(binary)], check=True)
    return binary


def windows(tool, pid):
    return json.loads(subprocess.check_output([str(tool), str(pid)], text=True))


def capture(tool, executable, output, name, arguments, mode, settle):
    app = subprocess.Popen([str(executable), '--design-preview', '--settings-fixture=' + str(FIXTURE), *arguments],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        found = []
        deadline = time.time() + 15
        while not found and time.time() < deadline:
            time.sleep(0.25)
            found = windows(tool, app.pid)
        if not found:
            raise RuntimeError('no window appeared')
        time.sleep(settle)
        found = windows(tool, app.pid)
        target = output / (name + '.png')
        if mode == 'sheet':
            # The sheet is its own window over the library: capture the
            # library's area so both appear together.
            main = max(found, key=lambda w: w['w'] * w['h'])
            region = '%d,%d,%d,%d' % (main['x'], main['y'], main['w'], main['h'])
            subprocess.run(['screencapture', '-x', '-R', region, str(target)], check=True)
        else:
            subprocess.run(['screencapture', '-x', '-o', '-l', str(found[0]['id']), str(target)], check=True)
        if not target.exists() or target.stat().st_size < 10_000:
            raise RuntimeError('the capture is empty')
    finally:
        app.terminate()
        try:
            app.wait(timeout=10)
        except subprocess.TimeoutExpired:
            app.kill()
            app.wait()


def main():
    if sys.argv[1:] == ['--check']:
        # Only ask for (or confirm) Screen Recording permission.
        sys.exit(subprocess.run([str(windows_tool()), '--permission']).returncode)
    bundle = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / 'build/native-arm64/MoonlightLG.app').resolve()
    output = Path(sys.argv[2] if len(sys.argv) > 2 else ROOT / 'build/screenshots').resolve()
    executable = bundle / 'Contents/MacOS/MoonlightLG'
    if not executable.exists():
        sys.exit('MoonlightLG.app not found: ' + str(bundle))
    tool = windows_tool()
    if subprocess.run([str(tool), '--permission']).returncode != 0:
        sys.exit('Screen Recording permission is needed. Allow Terminal in System Settings → Privacy & Security → '
                 'Screen & System Audio Recording, quit and reopen Terminal, then run this again.')
    output.mkdir(parents=True, exist_ok=True)
    failed = []
    for name, arguments, mode, settle in SCREENS:
        try:
            capture(tool, executable, output, name, arguments, mode, settle)
            print('captured', name + '.png', flush=True)
        except Exception as error:
            failed.append(name)
            print('FAILED', name + ':', error, flush=True)
    print('Screenshots:', output)
    if failed:
        sys.exit('Not captured: ' + ', '.join(failed))


if __name__ == '__main__':
    main()
