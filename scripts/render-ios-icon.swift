#!/usr/bin/env swift
import AppKit

// Keep iOS artwork derived from the same SVG used by the Mac menu bar.
let source = "PiHoleControls/Assets.xcassets/MenuIcon.imageset/MenuIconStatus.svg"
let destination = "PiHoleControlsiOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
guard let image = NSImage(contentsOfFile: source), image.isValid,
      let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
          bytesPerRow: 4096, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    fatalError("Could not load the existing Pi-hole SVG or create the icon canvas.")
}
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
NSColor.white.setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024)).fill()
image.draw(in: NSRect(x: 128, y: 128, width: 768, height: 768),
           from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
guard let rendered = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:]) else {
    fatalError("Could not export the iOS icon.")
}
try png.write(to: URL(fileURLWithPath: destination))
print("Rendered existing Pi-hole artwork to \(destination)")
