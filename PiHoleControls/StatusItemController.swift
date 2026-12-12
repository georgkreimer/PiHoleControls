import AppKit
import Combine
import SwiftUI
import PiHoleKit

/// Uses the native status button so AppKit does not continuously snapshot a custom view hierarchy.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    let popover = NSPopover()
    private let store: PiHoleStore
    private let renderer = StatusItemImageRenderer()
    private var cancellables = Set<AnyCancellable>()

    init(store: PiHoleStore) {
        self.store = store
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        popover.behavior = .transient
        popover.delegate = self

        if let button = statusItem.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.isBordered = false
            button.target = self
            button.action = #selector(handleStatusItemClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Pi-hole Controls")
        }
        statusItem.length = renderer.size.width + 4

        store.$isBlockingEnabled
            .combineLatest(store.$remainingDisableSeconds)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled, remaining in
                self?.updateButton(enabled: enabled, remaining: remaining)
            }
            .store(in: &cancellables)
    }

    @objc private func handleStatusItemClick() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            togglePopover()
        } else if !store.isLoading {
            store.toggleBlocking()
        }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            showPopover(relativeTo: button.bounds, of: button)
        }
    }

    func showPopover(relativeTo bounds: NSRect, of anchor: NSView) {
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if popover.contentViewController == nil {
            popover.contentViewController = NSHostingController(rootView: ContentView()
                .environmentObject(store)
                .defaultAppStorage(store.preferences)
                .environment(\.dismissMenu, { [weak self] in self?.popover.performClose(nil) }))
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: bounds, of: anchor, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // Hidden SwiftUI trees, observers and pairing timelines should not remain alive between openings.
        popover.contentViewController = nil
    }

    func invalidate() {
        popover.performClose(nil)
        popover.contentViewController = nil
        cancellables.removeAll()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func updateButton(enabled: Bool?, remaining: Int?) {
        guard let button = statusItem.button else { return }
        let timer = remaining.map { String(format: "%d:%02d", $0 / 60, $0 % 60) }
        let image = renderer.image(enabled: enabled, timerText: timer, appearance: button.effectiveAppearance)
        if button.image !== image { button.image = image }
        let title = BlockingState(enabled: enabled).title
        let description = timer.map { "\(title), \($0) remaining" } ?? title
        if button.toolTip != description {
            button.toolTip = description
            button.setAccessibilityValue(description)
        }
    }
}

/// A bounded cache: three template variants and only the latest countdown image.
@MainActor
final class StatusItemImageRenderer {
    private let source: NSImage?
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
    private var templates: [CGFloat: NSImage] = [:]
    private var countdown: (text: String, alpha: CGFloat, appearance: NSAppearance.Name, image: NSImage)?
    let size: NSSize

    init(image: NSImage? = NSImage(named: "MenuIcon")) {
        source = image?.trimmedToAlphaBounds().resizedForStatusBar(maxDimension: 15, template: true)
        size = NSSize(width: ceil(max(15, "00:00".size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        ]).width)), height: 20)
    }

    func image(enabled: Bool?, timerText: String?, appearance: NSAppearance) -> NSImage? {
        guard source != nil else { return nil }
        let alpha: CGFloat = enabled.map { $0 ? 1 : 0.35 } ?? 0.5
        if let timerText {
            if let countdown, countdown.text == timerText, countdown.alpha == alpha,
               countdown.appearance == appearance.name { return countdown.image }
            let image = render(alpha: alpha, text: timerText, appearance: appearance)
            countdown = image.map { (timerText, alpha, appearance.name, $0) }
            return image
        }
        countdown = nil
        if let image = templates[alpha] { return image }
        let image = render(alpha: alpha, text: nil, appearance: appearance)
        templates[alpha] = image
        return image
    }

    private func render(alpha: CGFloat, text: String?, appearance: NSAppearance) -> NSImage? {
        guard let source else { return nil }
        let result = NSImage(size: size)
        for scale in [1, 2] {
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.clear(CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
            context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            appearance.performAsCurrentDrawingAppearance {
                let iconRect = NSRect(x: (size.width - source.size.width) / 2,
                    y: (size.height - source.size.height) / 2 + 1,
                    width: source.size.width, height: source.size.height)
                source.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: alpha)
                if let text {
                    NSColor.labelColor.setFill()
                    iconRect.fill(using: .sourceIn)
                    let shadow = NSShadow()
                    shadow.shadowBlurRadius = 2
                    shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: font, .foregroundColor: NSColor.white, .shadow: shadow
                    ]
                    let textSize = text.size(withAttributes: attributes)
                    text.draw(at: NSPoint(x: (size.width - textSize.width) / 2,
                        y: (size.height - textSize.height) / 2 + 1), withAttributes: attributes)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            bitmap.size = size
            result.addRepresentation(bitmap)
        }
        result.isTemplate = text == nil
        return result
    }
}

private extension NSImage {
    func resizedForStatusBar(maxDimension: CGFloat = 14, template: Bool) -> NSImage {
        let copy = self.copy() as? NSImage ?? self
        let originalSize = copy.size
        if originalSize.width > 0, originalSize.height > 0 {
            let scale = min(maxDimension / originalSize.width, maxDimension / originalSize.height)
            copy.size = NSSize(width: originalSize.width * scale, height: originalSize.height * scale)
        } else {
            copy.size = NSSize(width: maxDimension, height: maxDimension)
        }
        copy.isTemplate = template
        return copy
    }

    func trimmedToAlphaBounds() -> NSImage {
        guard let cgImage = self.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = cgImage.dataProvider?.data else { return self }

        let alphaInfo = cgImage.alphaInfo
        let alphaOffset: Int
        switch alphaInfo {
        case .premultipliedLast, .last, .noneSkipLast:
            alphaOffset = cgImage.bitsPerPixel / 8 - 1
        case .premultipliedFirst, .first, .noneSkipFirst:
            alphaOffset = 0
        default:
            return self
        }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = cgImage.bitsPerPixel / 8
        let bytesPerRow = cgImage.bytesPerRow
        guard bytesPerPixel >= 4, let ptr = CFDataGetBytePtr(data) else { return self }

        var minX = width
        var maxX = 0
        var minY = height
        var maxY = 0

        for y in 0..<height {
            let row = ptr + y * bytesPerRow
            for x in 0..<width {
                let pixel = row + x * bytesPerPixel
                let alpha = pixel[alphaOffset]
                if alpha > 0 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
        }

        if minX > maxX || minY > maxY { return self }

        let rect = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cropped = cgImage.cropping(to: rect) else { return self }

        let trimmed = NSImage(cgImage: cropped, size: NSSize(width: rect.width, height: rect.height))
        trimmed.isTemplate = self.isTemplate
        return trimmed
    }
}
