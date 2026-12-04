#!/bin/bash
# Builds ClaudeUsage (Release, signed to run locally) and installs it for the current user.
# Usage: scripts/install.sh [destination-folder]   (default: ~/Applications)
set -euo pipefail

cd "$(dirname "$0")/.."
DEST="${1:-$HOME/Applications}"
DERIVED="build/DerivedData"
BUILT="$DERIVED/Build/Products/Release/ClaudeUsage.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

mkdir -p build
echo "Building…"
# xcodebuild records the whole environment in its build data (build/DerivedData/…/XCBuildData).
# Build with a minimal environment so credentials exported in the shell never land on disk.
if ! env -i HOME="$HOME" USER="${USER:-$(id -un)}" TMPDIR="${TMPDIR:-/tmp}" LANG="en_US.UTF-8" \
        PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
        xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -configuration Release \
        -derivedDataPath "$DERIVED" build > build/xcodebuild.log 2>&1; then
    grep -E "error:|BUILD FAILED" build/xcodebuild.log || tail -20 build/xcodebuild.log
    exit 1
fi

echo "Installing to $DEST/ClaudeUsage.app…"
pkill -x ClaudeUsage 2>/dev/null || true
mkdir -p "$DEST"
rm -rf "$DEST/ClaudeUsage.app"
ditto "$BUILT" "$DEST/ClaudeUsage.app"

# Xcode registers the build product with Launch Services; drop that registration so the
# system sees only the installed copy of the widget extension.
"$LSREGISTER" -u "$PWD/$BUILT" > /dev/null 2>&1 || true
"$LSREGISTER" -f "$DEST/ClaudeUsage.app"

open "$DEST/ClaudeUsage.app"
echo "Done. The gauge icon appears in the menu bar; add the widget via 'Edit Widgets…' → Claude Usage."
