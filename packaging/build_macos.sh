#!/bin/bash
#
# Build T.R.A.N.S. as a native macOS application.
#
#   ./packaging/build_macos.sh              # build
#   ./packaging/build_macos.sh --clean      # discard previous build first
#
# The result is dist/T.R.A.N.S..app — double-clickable, no terminal needed.
#
# It must be built from the arm64 virtualenv: PyInstaller freezes whatever
# interpreter runs it, so building from the x86_64 `trans` venv would silently
# produce an Intel app that runs under Rosetta.
set -euo pipefail
cd "$(dirname "$0")/.."

VENV="${TRANS_BUILD_VENV:-$HOME/.virtualenvs/trans-arm64}"
PY="$VENV/bin/python"

# Build OUTSIDE the project directory, and outside iCloud Drive.
#
# This repository lives under ~/Documents, which is synced by iCloud. The
# File Provider stamps com.apple.fileprovider.fpfs#P and com.apple.FinderInfo
# onto directories it manages — including every .framework inside a freshly
# built bundle — and `codesign` refuses to sign anything carrying them
# ("resource fork, Finder information, or similar detritus not allowed").
# `xattr -cr` does not help: the attributes are reapplied by the sync daemon.
# ~/Library/Caches is local, so nothing is added behind our backs.
BUILD_ROOT="${TRANS_BUILD_DIR:-$HOME/Library/Caches/TRANS-build}"
WORKPATH="$BUILD_ROOT/work"
DISTPATH="$BUILD_ROOT/dist"
APP="$DISTPATH/T.R.A.N.S..app"

# ---------------------------------------------------------------- checks
[ -x "$PY" ] || {
    echo "error: no interpreter at $PY" >&2
    echo "Create it with:" >&2
    echo "  /usr/bin/python3 -m venv $VENV" >&2
    echo "  $VENV/bin/pip install --only-binary :all: 'numpy<2' PySide6 pandas \\" >&2
    echo "      scipy scikit-learn matplotlib Pillow h5py tifffile \\" >&2
    echo "      access2theMatrix gwyfile pyobjc-framework-Cocoa pyinstaller" >&2
    exit 1
}

ARCH="$("$PY" -c 'import platform; print(platform.machine())')"
if [ "$ARCH" != "arm64" ]; then
    echo "error: $PY is $ARCH, not arm64." >&2
    echo "This branch builds the native Apple Silicon app; an x86_64" >&2
    echo "interpreter would produce a Rosetta build instead." >&2
    exit 1
fi

"$PY" -c 'import PyInstaller' 2>/dev/null || {
    echo "error: PyInstaller is not installed in $VENV" >&2
    exit 1
}

# ---------------------------------------------------------------- icon
# Cheap, and the .icns is derived from the .png rather than committed twice.
./packaging/make_icns.sh

# ---------------------------------------------------------------- build
if [ "${1:-}" = "--clean" ]; then
    echo "removing $BUILD_ROOT"
    rm -rf "$BUILD_ROOT"
fi
mkdir -p "$WORKPATH" "$DISTPATH"

echo "building with $("$PY" -c 'import sys,platform; print(sys.version.split()[0], platform.machine())')"
echo "build dir: $BUILD_ROOT"
"$PY" -m PyInstaller packaging/TRANS.spec --noconfirm \
    --distpath "$DISTPATH" --workpath "$WORKPATH"

[ -d "$APP" ] || { echo "error: $APP was not produced" >&2; exit 1; }

# gwyfile reads its own version from importlib.metadata at import time; a
# bundle without its dist-info imports it as a failure and silently writes
# no .gwy. That shipped for months. Refuse to ship it again.
if ! ls -d "$APP"/Contents/*/gwyfile-*.dist-info >/dev/null 2>&1 \
   && ! ls -d "$APP"/Contents/*/*/gwyfile-*.dist-info >/dev/null 2>&1; then
    echo "error: gwyfile dist-info is missing from the bundle; .gwy export would be silently disabled" >&2
    echo "       (packaging/TRANS.spec must copy_metadata('gwyfile'))" >&2
    exit 1
fi

# ---------------------------------------------------------------- bytecode
# src/ ships as plain .py (so code updates can replace it) and the app runs
# with dont_write_bytecode, since writing into a signed bundle breaks the
# signature. Compile it here, before signing; unchecked-hash .pycs are used
# whatever the copied files' timestamps are.
SRC_IN_APP="$APP/Contents/Resources/src"
[ -f "$SRC_IN_APP/main.py" ] || { echo "error: src/ is missing from the bundle ($SRC_IN_APP)" >&2; exit 1; }
# pycache_prefix=None: Apple's Python otherwise puts them in ~/Library/Caches.
"$PY" -c 'import sys, compileall, py_compile; sys.pycache_prefix = None; ok = compileall.compile_dir(sys.argv[1], quiet=1, invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH); sys.exit(0 if ok else 1)' "$SRC_IN_APP"
ls "$SRC_IN_APP"/__pycache__/main.*.pyc >/dev/null || { echo "error: no bytecode was written into the bundle" >&2; exit 1; }
echo "compiled $SRC_IN_APP"

# ---------------------------------------------------------------- sign
# Ad-hoc signature. Enough for the app to launch on this Mac; it is NOT a
# Developer ID signature, so a copy sent to someone else is still quarantined
# by Gatekeeper (see packaging/README.md).
#
# Strip extended attributes first. Several files under assets/ carry Finder
# metadata (the "@" in `ls -l`), and it gets copied into the bundle; codesign
# refuses to sign anything with one, with the somewhat opaque message
# "resource fork, Finder information, or similar detritus not allowed".
echo "clearing extended attributes"
xattr -cr "$APP"

echo "signing (ad-hoc)"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP" && echo "signature verifies"

echo
echo "built: $APP  ($(du -sh "$APP" | cut -f1))"
echo "architecture: $(lipo -archs "$APP/Contents/MacOS/TRANS" 2>/dev/null || echo unknown)"

# --install replaces the copy in /Applications — the one that is actually
# launched. Installing to ~/Applications instead left two copies, and the
# Dock kept opening the stale /Applications one (2026-11-12). Any copy in
# ~/Applications is moved to the Trash so only one remains.
if [ "${1:-}" = "--install" ] || [ "${2:-}" = "--install" ]; then
    # Never install a bundle older than the source it is supposed to carry.
    # A build that failed early leaves the previous dist in place, and
    # copying that forward looks exactly like a successful update.
    NEWEST_SRC="$(find src -type f \( -name '*.py' -o -name '*.qml' -o -name '*.js' \) -newer "$APP/Contents/MacOS/TRANS" | head -1)"
    if [ -n "$NEWEST_SRC" ]; then
        echo "error: $APP is older than $NEWEST_SRC — refusing to install a stale build" >&2
        exit 1
    fi
    if pgrep -f "T.R.A.N.S..app/Contents/MacOS/TRANS" >/dev/null; then
        echo "error: TRANS is running — quit it before installing" >&2
        exit 1
    fi
    DEST="/Applications/T.R.A.N.S..app"
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    if [ -d "$HOME/Applications/T.R.A.N.S..app" ]; then
        mv "$HOME/Applications/T.R.A.N.S..app" \
           "$HOME/.Trash/T.R.A.N.S. ($(date +%Y%m%d-%H%M%S)).app"
    fi
    echo "installed: $DEST"
fi

echo
printf 'run it:      open "%s"\n' "$APP"
echo "install it:  ./packaging/build_macos.sh --install"
