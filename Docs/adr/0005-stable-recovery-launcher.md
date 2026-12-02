# ADR 0005: Stable recovery launcher

## Status

Accepted (1.1.2)

## Context

An `SMAppService.agent` job carries a launch constraint (LWCR) that launchd
enforces on every spawn. For ad-hoc signed code it is the cdhash of the
program as Background Task Management (BTM) recorded it when the item was
created. Every ad-hoc build has a new cdhash, so after an update the
recovery agent was refused (`OS_REASON_CODESIGNING`, then EX_CONFIG 78)
until the app was opened and registered it again — after a restart, nothing
recovered the app.

Observed on macOS 27.2 (`log show`, `launchctl print`):

- A refused spawn makes launchd ask smd to "repair" the LWCR. For ad-hoc code
  this fails (`Unable to update LWCR with smd: 22`), BTM drops the item and the
  job keeps failing with `copy_bundle_path(...) record not found` → EX_CONFIG.
- `register()` reuses an existing BTM item (`found existing item`) together
  with its old LWCR, so re-registering right after an update is refused too.
  BTM recreates the item for the program on disk once the refused one is
  dropped; only the next `register()` picks that up.
- launchd checks only the program it spawns. A program that `execv`s another
  binary is not re-checked.

## Decision

The agent's `BundleProgram` is `donts3pRecoveryLauncher`, a tiny C program
committed prebuilt (`Resources/Launcher`) that execs the supervisor next to
it. Its cdhash never changes between releases, so the recorded LWCR stays
valid across updates. `verify-release.sh` rejects an ad-hoc build whose
launcher differs from the committed one. With Developer ID signing the LWCR
is team-based and the launcher is re-signed normally.

The app still records the launcher cdhash it registered and re-registers
when it differs, and re-registers an agent that should run but has no
supervisor process (at most every 2 minutes) to recover from a reused
stale BTM item.

## Consequences

- Updates no longer need the app to be opened for login recovery to work.
- Changing `launcher.c` changes the hash; users then need to open the app once.
- Updating from ≤ 1.1.1 needs one app launch: the deployed 1.1.1 record pins
  the old supervisor hash and nothing in a new build runs before that.
