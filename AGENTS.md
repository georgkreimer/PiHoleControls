# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build and Test Commands

```bash
# Build for macOS
xcodebuild -scheme PiHoleControls -destination "platform=macOS" build

# Run all tests
xcodebuild test -scheme PiHoleControls -destination "platform=macOS"

# Shared API/model/Keychain tests (not included in the app scheme)
swift test --package-path PiHoleKit

# Offline release-script regression tests
python3 scripts/tests/test_release.py

# iOS companion build
xcodebuild -scheme PiHoleControlsiOS -destination "generic/platform=iOS Simulator" build CODE_SIGNING_ALLOWED=NO

# iOS pairing UI regression tests (choose an installed simulator)
xcodebuild test -scheme PiHoleControlsiOS -destination "platform=iOS Simulator,name=iPhone 18 Pro,OS=latest" CODE_SIGNING_ALLOWED=NO

# Run unit tests only
xcodebuild test -scheme PiHoleControls -destination "platform=macOS" -only-testing:PiHoleControlsTests

# Run UI tests only
xcodebuild test -scheme PiHoleControls -destination "platform=macOS" -only-testing:PiHoleControlsUITests

# Run a single test by name
xcodebuild test -scheme PiHoleControls -destination "platform=macOS" -only-testing:PiHoleControlsTests/PiHoleStoreTests/fetchStatusBlockingEnabled

# Build release zip
./scripts/release.sh

# Build and upload to GitHub Releases (requires `gh` CLI)
./scripts/release.sh --upload
```

Requires Xcode 26.1+ and macOS 26.1+ for the macOS app target. PiHoleKit separately
supports macOS 14+ and iOS 17+. The iOS target is an unreleased companion with
selected-server controls, statistics, server management, QR pairing, and interactive
small/medium Home Screen widgets.

## Architecture Overview

macOS menu bar app that controls Pi-hole DNS blocking. Supports both Pi-hole v5 (legacy API) and v6 (modern REST API).

### Core Components

**PiHoleStore** (`PiHoleStore.swift`): Main-actor Mac state, preferences, 20-second polling, network monitoring and countdown. Capture the client and reserve the operation before scheduling its task. Retry transient status reads only, never ambiguous writes.

**PiHoleClient** (`PiHoleClient.swift`) — Stateless struct implementing `PiHoleClientProtocol`. Tries v6 endpoints first (`/api/dns/blocking`), falls back to v5 legacy API (`/admin/api.php`) on 404. Supports session-based auth (with CSRF), Bearer token, Token header, and query parameter auth modes. Sessions are cached in `PiHoleSessionCache` (a Swift actor with 25-min TTL) and auto-refreshed on 401/403.

**StatusItemController** (`StatusItemController.swift`): Owns the `NSStatusItem` and `NSPopover`. Left-click toggles blocking; right-click opens the popover. Uses the native status button with cached 1x/2x bitmap images rendered from the existing SVG, including the countdown overlay. Deduplicates visible state updates. Creates popover content on demand and releases it after closing.

**ContentView** (`ContentView.swift`) — SwiftUI popover with sliding navigation between status and settings views. Fixed 300pt width. Uses `HeightReader` to animate height transitions between views. Popover dismissal is threaded through a custom `dismissMenu` SwiftUI `EnvironmentKey`.

**SettingsView** (`SettingsView.swift`) — Standalone SwiftUI settings window (opened via macOS Settings menu). Connection testing uses the store and supports both v6 and the v5 fallback.

**PiHoleKit** (`PiHoleKit/Sources/PiHoleKit/`) contains the shared client, protocol,
session cache, Keychain helper, summary, and server configuration. Do not recreate
these types inside the app target after the package extraction.

### Data Flow

1. `PiHoleControlsApp` uses `@NSApplicationDelegateAdaptor` to bridge to `AppDelegate`
2. `AppDelegate` creates `PiHoleStore` and `StatusItemController` on launch
3. `StatusItemController` observes store's `@Published` properties via Combine
4. User actions call `PiHoleStore` methods, which create ephemeral `PiHoleClient` instances
5. Results update `@Published` properties, triggering UI updates

### UI Layer

Hybrid AppKit + SwiftUI. The menu bar icon uses `NSStatusBarButton.image`, not a custom subview hierarchy: custom status-item snapshots caused a continuous AppKit redraw loop on macOS 27.2.1. The popover content and settings window are SwiftUI hosted in `NSHostingController`. The popover is dismissed via a closure injected through `MenuDismissEnvironment`. Keep the image cache bounded and do not keep hidden popover graphs or timers alive between openings.

### Testing

Unit tests use **Swift Testing** (`import Testing`, `@Test`, `@Suite`, `#expect`);
UI tests use XCTest. Store tests inject a mock client, unique UserDefaults suite,
in-memory TokenStorage, disabled network monitoring, and a clock when needed.
Await the returned operation task rather than sleeping. API tests use URLProtocol
fixtures. Never use production preferences or the production Keychain account in
tests. App startup is isolated under XCTest and `--ui-testing`.

iOS UI tests use a Debug-simulator-only fixture scanner and unique preference
suites. Do not enable fixture scanning on physical devices or in Release builds.
Pairing confirmation uses an item-bound sheet with a non-optional payload and
view-local certificate consent; avoid separate visibility and optional-data state.

Widget actions use explicit pause/resume intents with captured server IDs, never
invert cached status or silently fall back from a deleted selected server. App and
extension share App Group preferences and the existing shared Keychain group;
credentials never enter widget snapshots. Keep the combined widget network budget
bounded, and mark cached status as last known on failures. The iOS icon is rendered
from the existing Mac SVG using `swift scripts/render-ios-icon.swift`; do not replace
the project's artwork with a generated logo.

Use shared BlockingState labels across platforms. Unreachable or expired widget
status must headline Status unavailable, with cached state secondary. Timeline
entries include local freshness expiry even if WidgetKit delays network refresh.
Mac settings share one layout and scroll only when screen height requires it;
preserve the natural-height measurement and existing slide/resize animations.
Widget composition must also be checked in the native Home Screen host, not just
WidgetPreviewScreen. On a disposable simulator, opt into WidgetHomeScreenTests
with `OTHER_SWIFT_FLAGS='$(inherited) -DPIHOLE_WIDGET_HOST_REVIEW'`; this build uses
fixture-only widget data and never reads credentials or contacts a server.
Keep relative date text and its surrounding words in one Text view: WidgetKit
stretches standalone dynamic dates, so a separate "ago" can drift across the row.

Use `BlockingRequest` for status, pause and resume. The client validates the
response against the requested change. Do not add a second read to confirm an
already confirmed write or block a control on statistics. Widget cache freshness
ends at the earlier of the known pause deadline and the 20-minute age limit.
Pi-hole owns timed-disable expiry. Countdown expiry only refreshes status; it must
not send an enable mutation. Requests capture their configuration identity so old
results cannot overwrite a new server's UI state.

### API Token Storage

Tokens are stored in macOS Keychain via `KeychainHelper` (service: `com.littleappventures.PiHoleControls`). On first launch, tokens migrate from `@AppStorage` (UserDefaults) to Keychain automatically.
