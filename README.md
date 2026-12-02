<p align="center">
  <img src="Assets/donts3p-icon.png" width="160" alt="donts3p icon">
</p>

<h1 align="center">donts3p</h1>

<p align="center">
  A tiny native macOS menu-bar app that keeps your Mac awake while the display is off.
</p>

<p align="center">
  <a href="https://github.com/jaymunsh/donts3p/releases/latest">Download</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#how-it-works">How it works</a>
</p>

## Overview

donts3p prevents **user-idle system sleep** so terminals, local servers, downloads, and AI agents can continue running. It stays out of the Dock and exposes a compact `Z³` status icon in the menu bar.

- Native Swift app with no third-party runtime
- Apple Silicon and macOS 14 or later
- One-click sleep-prevention toggle
- Display sleep and screen lock remain available
- Recovers the enabled state after login or an unexpected app exit
- Default mode makes no global power-setting changes and uses no privileged helper
- Optional **Labs** override for advanced users who explicitly authorize a persistent system-wide sleep setting

## Installation

### Download the release

1. Download `donts3p-macos-arm64.zip` from [Releases](https://github.com/jaymunsh/donts3p/releases/latest).
2. Extract the archive.
3. Move `donts3p.app` into `/Applications`.
4. Allow the first launch. The release is ad-hoc signed (not notarized), so macOS blocks it the first time:
   - **macOS 15 Sequoia or later:** double-click `donts3p.app` and dismiss the warning. Open **System Settings → Privacy & Security**, scroll to **Security**, click **Open Anyway** next to the donts3p message, then confirm with your password. Control-click → Open no longer bypasses this prompt.
   - **macOS 14 Sonoma:** in Finder, Control-click `donts3p.app` and select **Open**, then confirm.
5. On first Turn On, macOS may notify you that donts3p added a background item. Keep it allowed in **System Settings → General → Login Items & Extensions** so login recovery works; sleep prevention itself works either way.

Approve only this app. Never disable Gatekeeper globally.

### Updating

Replace `/Applications/donts3p.app` with the new build. Login recovery keeps working across updates, even if you restart before opening the new version.

Coming from 1.1.1 or earlier, open donts3p once after replacing it. The old recovery agent is pinned to the old build's code hash, so it cannot start the new one; the first launch moves the agent to the new build, and the app re-registers it again within about two minutes if macOS still holds the old record.

### Build from source

Requirements: Apple Silicon Mac, macOS 14+, Xcode Command Line Tools, and Swift 6.0+.

```sh
git clone https://github.com/jaymunsh/donts3p.git
cd donts3p
Scripts/package-adhoc.sh
```

The app is generated at `build/donts3p.app`, and the distributable archive at `release/donts3p-macos-arm64.zip`.

Run the tests with `swift test`. They use Swift Testing, which ships with the Command Line Tools, so Xcode is not required.

## Usage

Open donts3p and use its menu-bar icon:

- Circled check: sleep prevention is active and recently verified.
- Circled X: inactive, stale, degraded, or failed.
- **Turn On / Turn Off**: change the desired state.
- The menu shows active duration, power source, battery level, and login-recovery status (including when it needs approval).
- **Quit**: stop the menu-bar app.

The display may turn off and the screen may lock while background work continues.

### Labs: system sleep override

The optional Labs action applies macOS `pmset disablesleep` after an explicit warning and administrator authentication. It is **off by default**, requires AC power to enable, and is independent from normal sleep prevention.

Before changing anything, donts3p stores the exact Battery, AC, and optional UPS values. **Restore system sleep setting** restores and verifies those values. The app never receives or stores your administrator password.

This experimental override:

- persists after donts3p exits;
- may increase heat and energy use;
- does not guarantee that a MacBook will stay awake with its lid closed;
- must not be used in a bag or other poorly ventilated space.

If the app cannot restore the setting, keep its Application Support state and run:

```sh
Scripts/restore-system-sleep.sh
```

That script is an emergency fallback that sets the global `disablesleep` value back to 0 (`SleepDisabled 0` in `pmset -g`). The uninstall script refuses to remove donts3p state while an exact-restore snapshot remains.

## How it works

donts3p holds a macOS power-management assertion that blocks user-idle system sleep. An unprivileged per-user recovery supervisor restores an enabled session after login or an unexpected app exit without owning assertions or changing system-wide settings.

## Important limitation

**Closed-lid operation is not supported.** Closing a MacBook lid can still put the machine to sleep. Keep the lid open, or use a macOS-supported clamshell setup with the required external display, power, and input devices.

For supported closed-lid use, follow Apple's clamshell requirements: connect power, an external display, and an external keyboard and pointing device. Labs does not replace those platform requirements.

The app also cannot prevent shutdown, restart, updates, thermal protection, or battery exhaustion.

## Troubleshooting

**Login recovery shows "Needs approval".** Allow donts3p under **System Settings → General → Login Items & Extensions** (the menu has a shortcut). Sleep prevention keeps working meanwhile; only recovery after login or a crash waits for approval. Turning donts3p off in that list makes macOS force-quit the app; open it again and it keeps preventing sleep with recovery marked "Needs approval" until you allow it, after which the agent starts on its own.

**The menu-bar icon is missing.** On macOS 26 or later, check that donts3p is allowed under **System Settings → Menu Bar**. Opening donts3p again while it runs shows its status and this hint.

**Login recovery shows "Unavailable" after installing a downloaded release.** A quarantined embedded agent plist is not the cause on macOS 27.2: launchd logs `Unknown key for plist importer (key: _Quarantined …)` and still loads and runs the agent (tested with a quarantined `SMAppService` agent). Check what launchd reports:

```sh
launchctl print gui/$(id -u)/org.donts3p.recovery | grep -E "state|last exit"
```

## Uninstall

Quit donts3p, then run:

```sh
Scripts/uninstall-user.sh
rm -rf /Applications/donts3p.app
```

## Release verification

```sh
Scripts/verify-release.sh release/donts3p-macos-arm64.zip
```

The package script verifies the app bundle, embedded recovery agent, signatures, and extracted archive before reporting success.

### Signed and notarized release

Releases are ad-hoc signed by default. With an Apple Developer Program membership, one command builds a Developer ID signed (hardened runtime, secure timestamp), notarized, and stapled release:

```sh
Scripts/release-signed.sh "Developer ID Application: Your Name (TEAMID)" donts3p-notary
```

One-time setup:

1. Join the [Apple Developer Program](https://developer.apple.com/programs/) (paid, yearly).
2. Create a **Developer ID Application** certificate (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application, or developer.apple.com → Certificates) and keep it with its private key in the login keychain. `security find-identity -v -p codesigning` must list it.
3. Create an app-specific password at [account.apple.com](https://account.apple.com) → Sign-In and Security → App-Specific Passwords, then store notary credentials once:
   ```sh
   xcrun notarytool store-credentials donts3p-notary --apple-id <apple-id> --team-id <TEAMID>
   ```

The script checks the identity and profile first, signs the app and both helpers with fixed identifiers and `Resources/App/donts3p.entitlements` (intentionally empty: no hardened-runtime exceptions are needed), verifies hardened runtime on every executable, submits to the notary service, staples the ticket, checks Gatekeeper with `spctl`, and writes `release/donts3p-macos-arm64.zip`. Signing with hardened runtime and running the launcher → supervisor exec under it were tested with a self-signed certificate; notarization itself needs the real certificate.

## License

MIT © jaymunsh. See [LICENSE](LICENSE).
