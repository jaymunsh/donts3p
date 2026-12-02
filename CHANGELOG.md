# Changelog

All notable changes to donts3p are documented here.

## [1.1.2] - 2026-12-02

### Fixed

- Login recovery survives updates and restarts without reopening the app: launchd now spawns a committed launcher whose code hash never changes, and the app re-registers an agent that should run but does not. Coming from 1.1.1 or earlier, open the app once after updating.
- Labs system sleep override reads and verifies the global `SleepDisabled` value from `pmset -g`; enabling no longer fails verification and leaves the setting on. Snapshots saved by 1.1.1 still restore.
- The menu shows "On" for an override donts3p enabled instead of "Restore pending".

### Added

- `Scripts/release-signed.sh` builds a Developer ID signed, notarized, and stapled release.

## [1.1.1] - 2026-12-02

### Fixed

- Login recovery re-registers itself after the app is updated in place, so the supervisor no longer fails with `EX_CONFIG` against the previous build's code identity.
- Sleep prevention turns on even when the background item is not approved; the menu shows the approval state.
- Supervisor memory growth, startup crash paths, stale degraded records, and power-source detection.

### Changed

- Swift 6 language mode, Swift Testing, and CI.
- Menu dashboard layout, reopen notice, and a human-readable assertion reason.

## [1.1.0] - 2026-07-17

### Added

- Experimental Labs system sleep override with explicit macOS administrator authentication.
- Exact restoration of the previously recorded Battery, AC, and UPS `disablesleep` values.
- Recovery safeguards for failed, partial, or interrupted override operations.
- Emergency system sleep restoration script and uninstall protection while restoration is pending.
- Lightweight protection status dashboard in the menu-bar menu.

### Changed

- Replaced one-second status-icon polling with event-driven observation updates.
- Cached active and inactive status icons instead of redrawing them repeatedly.
- Reduced idle CPU usage to effectively zero in local sampling.
- Expanded documentation for closed-lid limitations, Labs risks, and restoration behavior.

### Notes

- Labs remains off by default and does not alter normal installation or operation unless explicitly enabled.
- The Labs override is persistent system-wide state and does not guarantee closed-lid operation.
- The supported target remains Apple Silicon with macOS 14 or later.

## [1.0.0] - 2026-07-17

- Initial public release of the native macOS menu-bar app.
- IOKit-based user-idle system sleep prevention with display sleep still allowed.
- Login recovery, status indication, ad-hoc packaging, and safe uninstall support.

[1.1.2]: https://github.com/jaymunsh/donts3p/releases/tag/v1.1.2
[1.1.1]: https://github.com/jaymunsh/donts3p/compare/v1.1.0...778a32022a5c1086635ae39c25cf7ea5e42ee49b
[1.1.0]: https://github.com/jaymunsh/donts3p/releases/tag/v1.1.0
[1.0.0]: https://github.com/jaymunsh/donts3p/releases/tag/v1.0.0
