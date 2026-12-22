#!/bin/bash
# Builds MurMur Flow on this Mac, puts it in Applications and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! xcrun --find swift >/dev/null 2>&1; then
    echo "Installing Apple's Command Line Tools first. Run this again when that finishes."
    xcode-select --install
    exit 1
fi

scripts/build-app.sh
osascript -e 'quit app id "com.murmurflow.app"' >/dev/null 2>&1 || true
rm -rf "/Applications/MurMur Flow.app"
ditto "dist/MurMur Flow.app" "/Applications/MurMur Flow.app"
open "/Applications/MurMur Flow.app"
