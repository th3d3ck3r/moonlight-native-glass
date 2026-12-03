#!/bin/bash
# Double-click to build MoonlightLG.app on this Mac.
#
# Needs only Apple's Command Line Tools (no Xcode). First run: checks the
# tools, downloads a private Python and Qt 6.11.2 into this folder (about
# 1.5 GB, nothing system-wide), then builds. Later runs reuse everything.
#
# Optional argument when run from Terminal: arm64 | x86_64 | universal
# (default: this Mac's own architecture).

set -uo pipefail
cd "$(dirname "$0")" || exit 1
ROOT="$(pwd)"
mkdir -p build
LOG="$ROOT/build/build-log.txt"
exec > >(tee "$LOG") 2>&1

QT_VERSION="6.11.2"
AQT_REVISION="073e34d7c2ab4ae6961ed7cca690b3abd5ba5a7e"
CACHE="$ROOT/build/xcode-dependencies"   # same cache the optional Xcode project uses
MIN_FREE_GB=${MOONLIGHTLG_MIN_FREE_GB:-15}

bold=$'\e[1m'; red=$'\e[31m'; green=$'\e[32m'; yellow=$'\e[33m'; reset=$'\e[0m'
step() { echo; echo "${bold}==> $*${reset}"; }
ok()   { echo "   ${green}✓${reset} $*"; }
warn() { echo "   ${yellow}!${reset} $*"; }
fail() {
    echo; echo "${red}${bold}✗ $*${reset}"
    echo "   A full log is in: build/build-log.txt"
    echo; read -r -p "Press Return to close this window." _ || true
    exit 1
}
ask() { local reply; read -r -p "   $1 [y/N] " reply || true; [[ "$reply" =~ ^[Yy] ]]; }

version_at_least() { # version_at_least HAVE NEED  (numeric, dot-separated)
    awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, ".")
        for (i = 1; i <= (n > m ? n : m); i++) { p = x[i] + 0; q = y[i] + 0
            if (p > q) exit 0; if (p < q) exit 1 } exit 0 }'
}

echo "${bold}MoonlightLG local build${reset}"
echo "Folder: $ROOT"

# ---------------------------------------------------------------- checks
step "Checking this Mac"

[ "$(uname -s)" = "Darwin" ] || fail "This build needs macOS."
case "$ROOT" in
    *" "*) fail "The folder path contains a space, which Qt's build tools cannot handle.
   Move or rename the folder so its full path has no spaces (for example ~/Developer/MoonlightLG) and try again." ;;
esac

MACOS=$(sw_vers -productVersion)
version_at_least "$MACOS" "15.0" || fail "macOS $MACOS is too old. MoonlightLG needs macOS 15 or later."
ok "macOS $MACOS"

ARCH="${1:-$(uname -m)}"
case "$ARCH" in arm64|x86_64|universal) ;; *) fail "Unknown architecture '$ARCH'. Use arm64, x86_64 or universal." ;; esac
ok "Building for: $ARCH"

FREE_GB=$(df -g "$ROOT" | awk 'NR==2 {print $4}')
if [ "${FREE_GB:-0}" -lt "$MIN_FREE_GB" ]; then
    fail "Only ${FREE_GB} GB free. The first build needs about ${MIN_FREE_GB} GB."
fi
ok "${FREE_GB} GB free disk space"

step "Checking Apple's Command Line Tools (Xcode itself is not needed)"
DEV_DIR=$(xcode-select -p 2>/dev/null || true)
if [ -z "$DEV_DIR" ] || [ ! -d "$DEV_DIR" ]; then
    xcode-select --install >/dev/null 2>&1 || true
    fail "Apple's Command Line Tools are not installed.
   An installer window has been opened. Click Install, wait for it to finish, then run this again."
fi
ok "Developer tools at $DEV_DIR"

SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 0)
if ! version_at_least "$SDK_VERSION" "26.0"; then
    fail "Your Command Line Tools have the macOS $SDK_VERSION SDK; MoonlightLG needs the macOS 26 SDK.
   Update them in System Settings → General → Software Update (look for \"Command Line Tools for Xcode 26\"),
   or download them from https://developer.apple.com/download/all/ , then run this again."
fi
ok "macOS SDK $SDK_VERSION"

for tool in clang clang++ swiftc lipo otool install_name_tool make; do
    xcrun --find "$tool" >/dev/null 2>&1 || fail "The tool '$tool' is missing from the Command Line Tools. Reinstall them:
   sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install"
done
ok "Compilers and linker tools"
command -v git >/dev/null || fail "git was not found. It comes with the Command Line Tools; reinstall them."
ok "git"

if xcrun --sdk macosx metal --version >/dev/null 2>&1 && xcrun --find actool >/dev/null 2>&1; then
    ok "Metal and asset compilers found: animations and artwork are compiled from source"
else
    ok "Using the bundled compiled animations and artwork (these compilers ship only with Xcode)"
    [ -f prebuilt/visual-resources/default.metallib ] || fail "Missing prebuilt/visual-resources. Re-download the full source package."
fi

step "Checking source folder"
if [ ! -e moonlight-common-c/moonlight-common-c/src ] && [ -d .git ]; then
    echo "   Fetching git submodules…"
    git submodule update --init --recursive --depth 1 || fail "Could not fetch the git submodules."
fi
for path in moonlight-common-c/moonlight-common-c/src qmdnsengine/qmdnsengine/src app/SDL_GameControllerDB/gamecontrollerdb.txt; do
    [ -e "$path" ] || fail "Missing $path. Re-download and unzip the full source package."
done
ok "All bundled sources are present"
if [ -f deps/v19/macos-universal.zip ]; then
    ok "Moonlight dependency package is bundled"
else
    ok "Moonlight dependency package will be downloaded (git checkout)"
fi

# ---------------------------------------------------------------- tools
step "Preparing build tools (first run downloads them once)"
mkdir -p "$CACHE"
if ! curl -sfI --max-time 15 https://download.qt.io >/dev/null && [ ! -x "$CACHE/qt/$QT_VERSION/macos/bin/qmake" ]; then
    fail "Cannot reach download.qt.io. The first build needs internet access to download Qt."
fi

PYTHON=$(/usr/bin/python3 - "$ROOT" "$CACHE" <<'PY'
import hashlib, json, pathlib, platform, sys, tarfile, urllib.request
root, cache = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
manifest = json.loads((root / "scripts/xcode-python.json").read_text())
arch = "arm64" if platform.machine() in ("arm64", "aarch64") else "x86_64"
spec = manifest["architectures"][arch]
folder = cache / ("python-" + manifest["release"] + "-" + arch)
interpreter = folder / "python/bin/python3"
if not interpreter.exists():
    folder.mkdir(parents=True, exist_ok=True)
    archive = folder / "python.tar.gz"
    print("   Downloading a private Python " + manifest["python"] + "…", file=sys.stderr)
    urllib.request.urlretrieve(spec["url"], archive)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if digest != spec["sha256"]:
        archive.unlink()
        sys.exit("Private Python download failed its SHA-256 check")
    with tarfile.open(archive) as package:
        package.extractall(folder)
    archive.unlink()
print(interpreter)
PY
) || fail "Could not prepare Python."
ok "Python $("$PYTHON" -c 'import platform; print(platform.python_version())')"

VENV="$CACHE/aqt-$AQT_REVISION"
if [ ! -f "$VENV/.installed" ]; then
    echo "   Installing the Qt installer (aqtinstall)…"
    "$PYTHON" -m venv "$VENV" || fail "Could not create a Python environment."
    "$VENV/bin/python3" -m pip install --disable-pip-version-check -q \
        "git+https://github.com/miurahr/aqtinstall.git@$AQT_REVISION" || fail "Could not install aqtinstall."
    echo "$AQT_REVISION" > "$VENV/.installed"
fi
ok "aqtinstall"

QT_BIN="$CACHE/qt/$QT_VERSION/macos/bin"
if [ ! -x "$QT_BIN/qmake" ]; then
    echo "   Downloading Qt $QT_VERSION (about 1 GB, one time only)…"
    "$VENV/bin/python3" -m aqt install-qt mac desktop "$QT_VERSION" clang_64 -O "$CACHE/qt" \
        || fail "Qt $QT_VERSION could not be installed."
fi
[ "$("$QT_BIN/qmake" -query QT_VERSION)" = "$QT_VERSION" ] || fail "The Qt in $CACHE/qt is not $QT_VERSION. Delete that folder and run again."
ok "Qt $QT_VERSION"

# ---------------------------------------------------------------- build
step "Building MoonlightLG ($ARCH). The first build takes 15–40 minutes."
export PATH="$QT_BIN:$(dirname "$PYTHON"):$PATH"
START=$(date +%s)
bash scripts/build-native-macos.sh "$ARCH" || fail "The build failed. The error is just above; the full log is in build/build-log.txt."
MINUTES=$(( ($(date +%s) - START) / 60 ))

APP="$ROOT/build/native-$ARCH/MoonlightLG.app"
[ -d "$APP" ] || fail "The build finished but $APP was not found."

step "Done in about $MINUTES minutes"
ok "Built: build/native-$ARCH/MoonlightLG.app"
echo "   It is ad-hoc signed for this Mac. Your settings and paired hosts carry over from"
echo "   the GitHub builds because the app keeps the same identity."
if ask "Copy it to /Applications now (replacing any existing MoonlightLG)?"; then
    if pgrep -x MoonlightLG >/dev/null; then fail "Quit MoonlightLG first, then run this again (the build is kept)."; fi
    rm -rf "/Applications/MoonlightLG.app" && ditto "$APP" "/Applications/MoonlightLG.app" \
        && ok "Installed to /Applications/MoonlightLG.app" || warn "Could not copy; drag it from the Finder window instead."
fi
open -R "$APP"
echo; read -r -p "Press Return to close this window." _ || true
