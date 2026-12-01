# macOS Idle Resource Regression

## Measurement

Measured the installed signed Release app on an Apple Silicon Mac running macOS
27.2.1, with its saved configuration, closed popover and unchanged 20-second polling.

| Metric | Before | After |
| --- | --- | --- |
| Idle CPU (`top`) | 46.6-65.1% | 0.0-0.1% |
| Physical footprint (`sample`) | 44.5 MB | 20.5 MB |

The after measurement included eight samples spaced four seconds apart, spanning
a normal refresh cycle. These are local observations, not cross-device guarantees;
opening the UI loads additional framework resources. Footprint is not process RSS.
The final installed build's shorter startup spot-check measured 0.0-0.2% CPU and
20-21 MB footprint.

## Cause and Fix

The hot stack was AppKit's `NSStatusItem _updateReplicants` and
`_redrawReplicantSnapshot:sourceView:`, repeatedly laying out and rasterizing the
custom image/text subview hierarchy. Networking was not the sampled CPU hotspot.

Use the native `NSStatusBarButton.image` with small cached bitmap representations
of the same SVG. Cache three template opacity variants and only the latest
appearance-aware countdown image. Deduplicate unchanged published states so normal
refreshes do not touch the button. Create SwiftUI popover content only on opening
and release it in `popoverDidClose`, preserving the existing animations.

## Verification

The after sample's main thread was waiting for events; the snapshot loop was gone.
Mac unit/layout tests cover the existing behavior plus bitmap reuse, 1x/2x output,
countdown appearance/time changes, old-image release, and popover creation,
disposal and reopening. Lifecycle tests use isolated preferences, in-memory
credentials and a mock client; they never change live Pi-hole blocking.

See Apple's [native status button documentation](https://developer.apple.com/documentation/appkit/nsstatusitem/button).
