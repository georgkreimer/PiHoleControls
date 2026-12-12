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
- Pair an iPhone by QR code without retyping the server address and credential
- Choose a hostname-first Tailscale pairing address from your own tailnet
- Native cached menu-bar rendering, with popover content loaded only while open

Pi-hole runs the pause timer, so you can quit the app without cancelling it.
If a request times out, the app checks status rather than repeating the pause
and potentially restarting the timer. When status is unknown, clicking the
menu bar icon refreshes it without changing blocking.

## What's New in v0.10

- The Mac popover slides and resizes without bouncing, respects Reduce Motion,
  and stays the same height when a connection test succeeds.
- Pause and Resume use Pi-hole's confirmation without a second request. A timeout
  triggers a status check instead of repeating the command.
- Switching servers discards late results from the previous connection. The Mac
  app no longer rewrites saved credentials at startup.
- In the iPhone beta, the dashboard remembers the selected server and keeps
  controls available while statistics load. Widgets stop treating an expired
  pause as current until Pi-hole confirms the status.

### v0.9

- Fixed a continuous Mac menu-bar redraw loop. In a local idle measurement, CPU
  fell from 47-65% to 0-0.2%, and physical memory footprint from about 45 MB to
  21 MB. Results depend on the machine and whether the UI is open; see the
  [profiling notes](docs/performance/2026-12-01-macos-idle-profile.md).
- Unified settings and kept QR pairing and the Tailscale picker inside the existing
  panel, with scrolling where needed and the same smooth height transitions.
- Added interactive small/medium iPhone widgets, a stable dashboard action layout,
  and clearer active, paused, and unavailable states in the iOS beta.
- Reused the original SVG for the Mac, iPhone icon, and widget mark.

## Installation

Download the latest release from the [Releases](../../releases) page, unzip, and drag `PiHoleControls.app` to your Applications folder.

The macOS app requires macOS 26.1 or later. GitHub release downloads contain the
Mac app only. The iPhone companion and widgets are a source/development beta;
there is no App Store or TestFlight download in this release.

> **Note**: Since the app is not notarized, macOS will block it on first launch. Right-click the app and select "Open" to bypass Gatekeeper.

## Configuration

1. Right-click the menu bar icon to open the popover, then tap **Settings**
2. Enter your Pi-hole host (e.g., `https://pi.hole` or `http://192.168.1.2:8080`)
3. Enter your API token (found in Pi-hole Admin → Settings → API)
4. Click **Test** to verify

Use HTTPS where possible. HTTP is supported for user-configured LAN/VPN servers,
but does not encrypt credentials at the application layer.

## iPhone Pairing

Choose **Pair iPhone** in Mac settings and **Pair with Mac** in the iOS beta.
Reveal the code on the Mac, scan it inside the iOS app, review the
address/security settings, then save. The credential is stored in iOS Keychain;
pairing itself does not contact Pi-hole. Camera scanning requires a supported
physical iPhone, not the simulator.

Treat the QR code as a password: anyone who photographs it can recover the API
credential. The five-minute import window is not credential revocation. If a code
is exposed, rotate the credential on Pi-hole.

Tailnet addresses only work when the phone has the necessary Tailscale connection
and access rules. A LAN-only Pi-hole does not automatically have a tailnet address;
it must run Tailscale itself or be reachable through a configured subnet router.

The Mac settings show **Pair iPhone**, with a **Tailscale...** address picker inside pairing.
Pairing stays inside the existing popover, with a Back button instead of opening
a separate QR window. The tailnet picker stays in that same surface and reads local
`tailscale status --json`, preserves the Pi-hole URL's scheme/port, and changes only
the pairing address. It filters devices to the current tailnet's DNS suffix,
excludes VPN provider endpoints, and prefers the reported `hostname.<tailnet>.ts.net`
address over IPs, which are available under **Address options**. Matching configured hostnames appear first; selecting the actual
Pi-hole device is still required. If the CLI is unavailable or blocked by the Mac app sandbox,
the screen provides manual instructions; you can edit the address in the pairing
screen. Discovery does not prove which LAN device runs Pi-hole or verify that the
service is listening. A different pairing origin does not inherit certificate bypass.

## iOS Companion Beta

The iOS companion includes a selected-server dashboard, query statistics,
pause/resume controls, date-based pause countdown, foreground refresh, and server
add/edit/delete forms with connection testing. After confirming pairing, the
dashboard connects to the selected server. It remembers that selection on
relaunch. You can pause or resume while statistics are still loading.

### Home Screen Widgets

Small and medium Home Screen widgets emphasize **Pause** while blocking is active
and **Resume** while paused, for one server. Set the pause time in **Settings > Quick Controls > Default
Pause** (1, 5, 15, 30, or 60 minutes; initially 5). The same default is used by the
dashboard's quick-pause button. Long-press a widget and choose **Edit Widget** to
select its server. Without a selection, it follows the app's selected server.

Open the updated app once, then add **Pi-hole Controls** from the Home Screen
widget gallery. The widget uses the existing shared Keychain credential; it does
not put credentials in preferences or its timeline. Keep Tailscale connected when
using a tailnet address. Status is periodically refreshed and includes its last
update time; an unreachable or stale server headlines **Status unavailable**, with
last-known data underneath and separate, explicit Pause and Resume recovery actions.
Actions require an unlocked device, affect only the widget's server, and do not
automatically retry timed pauses. At the known end of a timed pause, the widget
stops treating the cached status as current. It does not assume blocking resumed.

The iOS icon and widget mark reuse the Mac's existing Pi-hole SVG. Regenerate the
opaque 1024-pixel iOS icon with `swift scripts/render-ios-icon.swift`.

## Building from Source

Build with Xcode 26.1 or newer. The Mac app requires macOS 26.1+; the shared
`PiHoleKit` package supports macOS 14+ and iOS 17+. Running the iOS beta on a
physical iPhone requires your development signing configuration in Xcode.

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

# build the iOS companion and embedded widget for the simulator
xcodebuild -scheme PiHoleControlsiOS -destination "generic/platform=iOS Simulator" build CODE_SIGNING_ALLOWED=NO
```

## Releasing

A release script is included to build and optionally upload to GitHub Releases.

```bash
# build release zip only
./scripts/release.sh

# build and upload to github releases
# Commit first, then create and push the release tag at that commit.
# Replace X.Y with the app's MARKETING_VERSION.
git tag -a vX.Y -m "PiHoleControls vX.Y"
git push origin vX.Y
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
Publishing is public by default; `--draft` is an explicit opt-in.
Archive and export must succeed, and the exported executable and signature must
validate before a ZIP is created. Failure logs are retained in `build/archive.log`
and `build/export.log`; the script does not fall back to copying an archive product.

## License

MIT
