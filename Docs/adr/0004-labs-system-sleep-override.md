# ADR 0004: Labs System Sleep Override

- **Status:** Accepted — experimental, opt-in, default off
- **Decision:** donts3p may offer a one-shot administrator-authorized `pmset` override in Labs. It is not supported closed-lid mode and must not be represented as a guarantee.

## Boundary

The supported default remains the unprivileged IOKit assertion. Labs is independent and changes the persistent, system-wide `disablesleep` setting only after an explicit warning and macOS administrator authentication. The app never requests, receives, or stores a password.

Only fixed Apple tools and fixed values are allowed:

- Read: `/usr/bin/pmset -g` (global `SleepDisabled` line; a missing line means 0)
- Enable: `/usr/bin/pmset -a disablesleep 1`
- Restore: `/usr/bin/pmset -a disablesleep <saved value>` with a validated value `0` or `1`
- Authorization UI: `/usr/bin/osascript` with `administrator privileges`

No user-controlled path, executable, key, value, or shell fragment may enter these commands.

## Safety and restoration

1. Enabling is allowed only while AC power is connected.
2. Before mutation, persist the prior global value at `~/Library/Application Support/org.donts3p/system-sleep-override.json`.
3. Verify the global value after enabling and restoring.
4. Delete the snapshot only after exact restoration succeeds.
5. Failed mutation or verification retains the snapshot and displays an actionable diagnostic.
6. Uninstall refuses to continue while a snapshot exists.
7. `Scripts/restore-system-sleep.sh` is an emergency fallback that sets the value to `0`.

## Hardware verification (macOS 27.2.1, 2026-12-02)

`disablesleep` is a single system-wide value, not a per-profile one. Observed with the app's own Labs actions on AC power:

| Step | `pmset -g` | `pmset -g custom` |
| --- | --- | --- |
| Before (default) | no `SleepDisabled` line | no `disablesleep` line |
| After `pmset -a disablesleep 1` | `SleepDisabled 1` | no `disablesleep` line |
| After `pmset -a disablesleep 0` | `SleepDisabled 0` | no `disablesleep` line |

1.1.1 read per-profile values from `pmset -g custom`, so enabling always failed verification ("expected 1, found 0") and left the setting on with a pending restore. 1.1.2 reads and verifies the global `SleepDisabled` value, saves `{"sleepDisabled": n}`, and still reads snapshots written by 1.1.1 (any profile value 1 → 1, otherwise 0). Enable and restore were each run through the app on hardware after the fix and verified.

## User warning

The confirmation must state that the setting persists after app exit, may increase heat and battery drain, and does not guarantee operation with a MacBook lid closed. Users should keep the Mac ventilated and must not place an active machine in a bag.

## Distribution

The one-shot authorization approach works with the free ad-hoc ZIP distribution, although Gatekeeper may require manual approval and each privileged change can prompt for administrator authentication. Developer ID signing and notarization improve installation trust but do not remove administrator authorization.
