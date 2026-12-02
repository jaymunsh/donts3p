#!/bin/bash
# Builds, signs (Developer ID, hardened runtime), notarizes, and staples a release.
#
#   Scripts/release-signed.sh "Developer ID Application: Name (TEAMID)" <notarytool-profile>
#
# One-time setup: install the Developer ID Application certificate in the login
# keychain, then store notary credentials under a profile name:
#   xcrun notarytool store-credentials <profile> --apple-id <id> --team-id <TEAMID>
set -euo pipefail

if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
    printf 'usage: %s "Developer ID Application: Name (TEAMID)" <notarytool-keychain-profile>\n' "$0" >&2
    exit 64
fi
identity="$1"
profile="$2"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
archive_path="$repo_root/release/donts3p-macos-arm64.zip"

if ! security find-identity -v -p codesigning | grep -Fq "\"$identity\""; then
    printf 'Signing identity not found in the keychain: %s\n' "$identity" >&2
    security find-identity -v -p codesigning >&2
    exit 69
fi
xcrun notarytool history --keychain-profile "$profile" >/dev/null \
    || { printf 'notarytool profile "%s" is missing or invalid; see the header of this script.\n' "$profile" >&2; exit 69; }

app_path="$(DONTS3P_SIGN_IDENTITY="$identity" "$repo_root/Scripts/assemble-app.sh")"
"$repo_root/Scripts/verify-release.sh" "$app_path"
for code in "$app_path/Contents/MacOS/donts3p" "$app_path/Contents/Library/Helpers/donts3pRecoverySupervisor" \
            "$app_path/Contents/Library/Helpers/donts3pRecoveryLauncher" "$app_path"; do
    codesign -dv "$code" 2>&1 | grep -q 'flags=.*runtime' \
        || { printf 'Hardened runtime missing: %s\n' "$code" >&2; exit 1; }
done

mkdir -p "$repo_root/release"
submit_zip="$(mktemp -d)/donts3p-notarize.zip"
ditto -c -k --norsrc --keepParent "$app_path" "$submit_zip"
xcrun notarytool submit "$submit_zip" --keychain-profile "$profile" --wait --output-format json | tee /dev/stderr \
    | grep -q '"status" *: *"Accepted"' \
    || { printf 'Notarization was not accepted; inspect with: xcrun notarytool log <id> --keychain-profile %s\n' "$profile" >&2; exit 1; }

xcrun stapler staple "$app_path"
xcrun stapler validate "$app_path"
spctl --assess --type execute --verbose=2 "$app_path"

rm -f "$archive_path"
ditto -c -k --norsrc --keepParent "$app_path" "$archive_path"
"$repo_root/Scripts/verify-release.sh" "$archive_path"
printf '%s\n' "$archive_path"
