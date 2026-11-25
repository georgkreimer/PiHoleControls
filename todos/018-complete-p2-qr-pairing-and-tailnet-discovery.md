---
status: complete
priority: p2
issue_id: "018"
tags: [pairing, ios, macos, tailscale]
dependencies: []
---

# QR Pairing and Tailnet Discovery

## Problem Statement
Avoid entering existing Pi-hole configuration again on iPhone, and help select
the server's tailnet address without guessing that a LAN address identifies a peer.

## Findings
The Mac has stored configuration, while iOS currently has only a placeholder.
Pairing must protect the credential from accidental exposure and require import
review. A time-limited import code does not revoke an API credential after expiry.

## Recommended Action
Separate parallel workstreams for the Mac QR payload/screen and read-only Tailscale
peer discovery. Host integrates iOS scanning/review and authoritative verification.
No changes to the installed release, signing policy, or parked allowlist branch.

## Acceptance Criteria
- [x] Explicit reveal of QR with credential warning and expiry/hide behavior.
- [x] Strict versioned payload validation and offline tests.
- [x] iPhone scans, reviews, and saves configuration in preferences/Keychain.
- [x] Tailscale discovery is opt-in, read-only, cancellable, and fails clearly.
- [x] Peer selection is explicit; preserve scheme/port without guessed LAN mapping.
- [x] Both builds and relevant test suites pass; physical-device limits documented.

## Work Log
### 2026-11-25
Started native parallel workers with disjoint write ownership. Working tree was
clean on feat/ios-companion-app at the start. New feature work is not a release.

Implemented with disjoint worker ownership, then integrated locally. Package tests:
77 passed. Mac tests: 33 functions, including 14 Tailscale tests and rendered QR
round-trips for 32/512-byte credentials. iOS simulator build passed. Independent
read-only cross-reviews reported no confirmed findings. Import expiry is checked
again on save; a new origin does not inherit certificate bypass.

Not verified on physical iPhone: camera permission recovery, scanning and actual
Keychain import. Mac window/sheet lifecycle and live Tailscale CLI access from the
signed sandbox need hands-on testing. CLI failures provide manual fallback; no
sandbox exception or signing change was made. Installed v0.8 and the parked
allowlist branch are untouched. No commit, publication or installation performed.
