#!/bin/bash
set -euo pipefail

printf 'This emergency fallback turns the global disablesleep setting off (SleepDisabled 0).\n'
printf 'Prefer donts3p → Restore system sleep setting, which restores the value saved before enabling.\n'
/usr/bin/osascript -e 'do shell script "/usr/bin/pmset -a disablesleep 0" with administrator privileges'

if ! settings="$(/usr/bin/pmset -g)"; then
    printf 'Restore verification failed: unable to read macOS power settings.\n' >&2
    exit 1
fi
# disablesleep is one global value, shown by pmset -g as SleepDisabled (omitted when 0).
if printf '%s\n' "$settings" | /usr/bin/grep -Eq '^[[:space:]]*SleepDisabled[[:space:]]+1[[:space:]]*$'; then
    printf 'Restore verification failed: pmset -g still reports SleepDisabled 1.\n' >&2
    exit 1
fi

printf 'Normal system sleep is enabled for all power profiles.\n'
