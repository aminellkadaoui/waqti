#!/bin/bash
# Installs the freshly built app into /Applications and removes the build copy,
# so the Mac only ever has ONE Waqti (no second icon in Launchpad/Spotlight). Does not launch it.
set -euo pipefail
cd "$(dirname "$0")/.."
ditto build/Waqti.app /Applications/Waqti.app
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LS" -u build/Waqti.app 2>/dev/null || true
rm -rf build/Waqti.app
"$LS" -f /Applications/Waqti.app 2>/dev/null || true
echo "Installed /Applications/Waqti.app"
