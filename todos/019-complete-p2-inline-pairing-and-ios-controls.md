---
status: complete
priority: p2
issue_id: "019"
tags: [macos, ios, pairing, usability]
dependencies: ["018"]
---

# Integrate Pairing and Make iOS Usable

## Problem Statement
Pairing was hidden behind small icon-only buttons and opened a separate Mac
window. The iOS app exposed pairing but no useful controls after import.

## Findings
The installed Mac executable matched the latest test build. Pairing used a
dedicated NSWindowController, while iOS still displayed its placeholder content.

## Recommended Action
Put labeled actions in settings and show pairing inside the existing popover.
Add a selected-server dashboard, statistics, pause/resume, and server management.

## Acceptance Criteria
- [x] Visible Pair iPhone and Tailnet Address buttons fit the server card.
- [x] Pairing navigates inside the existing Mac UI, with Back and no QR window.
- [x] Rendered QR codes decode at the new 224-point maximum size.
- [x] iOS has selected-server controls, stats, and editable server connections.
- [x] Expiry remains server-managed; stale results cannot cross configurations.
- [x] Credentials remain in Keychain, with explicit import/delete confirmation.
- [x] Signed builds installed for testing; physical launch outcome reported in chat.

## Work Log
### 2026-11-25
Split iOS controller and UI ownership between parallel workers while integrating
the Mac flow locally. Shared suite: 93 tests passed, including 16 controller tests.
Mac suite: 35 test functions passed, including QR decoding and width/height layout
checks. Reviewed a fixture-only rendered pairing preview at 300-point width.
iOS simulator and physical-device builds succeeded. Mac signature and installed
binary hash verified; updated signed Mac/iPhone builds installed without removing
preferences or Keychain entries. No real blocking mutation used for verification.

Live camera pairing, tailnet service access from the signed sandbox, foreground
timing, and real-server control still require hands-on testing. Widgets remain
outside this follow-up. Changes remain uncommitted and unreleased.

### 2026-11-25: Tailnet picker correction
The picker incorrectly listed all peers, including Mullvad VPN endpoints, and
preferred IPs over device hostnames. It now filters to a single device label
under the current tailnet's MagicDNS suffix (legacy/Self metadata fallback),
retains personal exit nodes, and prefers the reported hostname-based DNS address.
Configured-host matches sort first without automatically confirming a device.
Shortened the explanatory copy and added a warning when MagicDNS is disabled.

All 40 Mac unit test functions passed, including new provider/suffix/ordering
regressions. A read-only check using the production parser against local CLI
status returned six own-tailnet devices, zero Mullvad endpoints, and hostname-first
addresses for all six; no device names or credentials were logged. Signed Release
build verified, installed in Applications with a backup, and launched. Installed
binary hash matches the build. No Pi-hole mutations or saved settings changes.
