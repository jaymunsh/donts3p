#!/bin/bash
# Rebuilds the committed recovery launcher. Its cdhash is what launchd pins the
# recovery agent to, so rebuilding it forces every user to reopen the app once
# after updating; do it only when launcher.c changes.
set -euo pipefail
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../Resources/Launcher" && pwd)"
clang -Os -arch arm64 -mmacosx-version-min=14.0 -o "$dir/donts3pRecoveryLauncher" "$dir/launcher.c"
codesign --force --sign - --identifier org.donts3p.recovery-launcher "$dir/donts3pRecoveryLauncher"
codesign -dvvv "$dir/donts3pRecoveryLauncher" 2>&1 | grep '^CDHash='
