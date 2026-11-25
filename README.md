# Pi-hole Controls

A macOS menu bar app to control your Pi-hole server. Quickly enable/disable ad blocking with a single click.

## Features

- Toggle Pi-hole blocking from the menu bar
- Timed disable (5, 30, 60 minutes or indefinitely)
- Countdown timer display when blocking is disabled
- Auto-refresh status every 20 seconds
- Supports Pi-hole v5 and v6 APIs
- Self-signed certificate support
- Launch at login
- Runs as a menu bar app (no dock icon by default, configurable)

Timed disables are scheduled on Pi-hole itself. The countdown is a display, not a
client-side re-enable command, so closing the Mac app does not cancel the server timer.

## Installation

Download the latest release from the [Releases](../../releases) page, unzip, and drag `PiHoleControls.app` to your Applications folder.

> **Note**: Since the app is not notarized, macOS will block it on first launch. Right-click the app and select "Open" to bypass Gatekeeper.

## Configuration

1. Right-click the menu bar icon to open the popover, then tap **Settings**
2. Enter your Pi-hole host (e.g., `https://pi.hole` or `http://192.168.1.2:8080`)
3. Enter your API token (found in Pi-hole Admin → Settings → API)
4. Click **Test** to verify

Use HTTPS where possible. HTTP is supported for user-configured LAN/VPN servers,
but does not encrypt credentials at the application layer.

## Building from Source

### Unreleased: iPhone Pairing

The development branch adds **Pair iPhone** in Mac settings and **Pair with Mac**
in the iOS app. Reveal the code on the Mac, scan it inside the iOS app, review the
address/security settings, then save. The credential is stored in iOS Keychain;
pairing itself does not contact Pi-hole. Camera scanning requires a supported
physical iPhone, not the simulator.

Treat the QR code as a password: anyone who photographs it can recover the API
credential. The five-minute import window is not credential revocation. If a code
is exposed, rotate the credential on Pi-hole.

Tailnet addresses only work when the phone has the necessary Tailscale connection
and access rules. A LAN-only Pi-hole does not automatically have a tailnet address;
it must run Tailscale itself or be reachable through a configured subnet router.
These additions are not part of the published v0.8 binary.

The Mac settings now show labeled **Pair iPhone** and **Tailnet Address** buttons.
Pairing stays inside the existing popover, with a Back button instead of opening
a separate QR window. The tailnet picker reads local
`tailscale status --json`, preserves the Pi-hole URL's scheme/port, and changes only
the pairing address. It filters devices to the current tailnet's DNS suffix,
excludes VPN provider endpoints, and prefers the reported `hostname.<tailnet>.ts.net`
address over IPs. Matching configured hostnames appear first; selecting the actual
Pi-hole device is still required. If the CLI is unavailable or blocked by the Mac app sandbox,
the screen provides manual instructions; you can edit the address in the pairing
screen. Discovery does not prove which LAN device runs Pi-hole or verify that the
service is listening. A different pairing origin does not inherit certificate bypass.

The macOS app target requires macOS 26.1+. Build with Xcode 26.1 or newer.
The shared `PiHoleKit` package supports macOS 14+ and iOS 17+; that does not lower
the app target's deployment requirement.

The unreleased iOS companion includes a selected-server dashboard, query statistics,
pause/resume controls, date-based pause countdown, foreground refresh, and server
add/edit/delete forms with connection testing. After confirming pairing, the
dashboard connects to the selected server. Controls never toggle every server at
once. Widgets and release polish remain pending.

```bash
# clone the repository
git clone https://github.com/georgkreimer/PiHoleControls.git
cd PiHoleControls

# build
xcodebuild -scheme PiHoleControls -destination "platform=macOS" build

# run tests
xcodebuild test -scheme PiHoleControls -destination "platform=macOS"

# shared API, storage, and model tests
swift test --package-path PiHoleKit

# release failure-path tests (no publishing)
python3 scripts/tests/test_release.py

# build the iOS scaffold without device signing
xcodebuild -scheme PiHoleControlsiOS -destination "generic/platform=iOS Simulator" build CODE_SIGNING_ALLOWED=NO
```

## Releasing

A release script is included to build and optionally upload to GitHub Releases.

```bash
# build release zip only
./scripts/release.sh

# build and upload to github releases
# Commit first, then create and push the release tag at that commit.
git tag -a v0.8 -m "PiHoleControls v0.8"
git push origin v0.8
./scripts/release.sh --upload

# with custom tag and notes
./scripts/release.sh -u -t v1.0 -n "first stable release"

# create as draft
./scripts/release.sh -u --draft
```

**Prerequisites**: GitHub CLI (`brew install gh`) and authentication (`gh auth login`).
Uploads require an existing remote release tag; the script never creates a tag on
GitHub's default branch implicitly.
The working tree must be clean and the local tag must identify the current commit.
The release script cleans only its own archive/export output, preserving other
builds under `build/`.
Archive and export must succeed, and the exported executable and signature must
validate before a ZIP is created. Failure logs are retained in `build/archive.log`
and `build/export.log`; the script does not fall back to copying an archive product.

## License

MIT
