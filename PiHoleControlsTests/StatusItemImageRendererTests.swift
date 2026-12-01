import AppKit
import Testing
@testable import PiHoleControls

@MainActor
struct StatusItemImageRendererTests {
    private let light = NSAppearance(named: .aqua)!
    private let dark = NSAppearance(named: .darkAqua)!

    @Test func unchangedStateReusesSmallRasterImages() throws {
        let renderer = StatusItemImageRenderer()
        for enabled in [true, false, nil] as [Bool?] {
            let image = try #require(renderer.image(enabled: enabled, timerText: nil, appearance: light))
            #expect(image === renderer.image(enabled: enabled, timerText: nil, appearance: dark))
            #expect(image.isTemplate)
            #expect(image.representations.count == 2)
            #expect(image.representations.allSatisfy { $0 is NSBitmapImageRep })
            #expect(image.size.height == 20)
            #expect(image.size.width < 40)
            let bitmap = try #require(image.representations.first as? NSBitmapImageRep)
            #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
            #expect(bitmap.pixelsWide == Int(image.size.width))
            #expect(image.representations.last?.pixelsWide == Int(image.size.width) * 2)
        }
    }

    @Test func countdownIsCachedButUpdatesForTimeAndAppearance() throws {
        let renderer = StatusItemImageRenderer()
        let first = try #require(renderer.image(enabled: false, timerText: "4:59", appearance: light))
        #expect(!first.isTemplate)
        #expect(first === renderer.image(enabled: false, timerText: "4:59", appearance: light))
        let next = try #require(renderer.image(enabled: false, timerText: "4:58", appearance: light))
        #expect(next !== first)
        let darkImage = try #require(renderer.image(enabled: false, timerText: "4:58", appearance: dark))
        #expect(darkImage !== next)
        for (name, image) in [("light", next), ("dark", darkImage)] {
            let bitmap = try #require(image.representations.last as? NSBitmapImageRep)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: "/tmp/pihole-menu-countdown-\(name).png"))
        }
    }

    @Test func oldCountdownImagesAreNotRetained() throws {
        let renderer = StatusItemImageRenderer()
        weak var first: NSImage?
        autoreleasepool {
            let image = renderer.image(enabled: false, timerText: "4:59", appearance: light)
            first = image
            #expect(image != nil)
        }
        _ = renderer.image(enabled: false, timerText: "4:58", appearance: light)
        #expect(first == nil)
    }
}
