// SPDX-License-Identifier: GPL-3.0-or-later
// Draws the app icon: a visor with a storage bar inside. Usage: swift make_icon.swift out.png
import AppKit
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.12, blue: 0.20, alpha: 1),
           ending: NSColor(srgbRed: 0.24, green: 0.29, blue: 0.45, alpha: 1))!.draw(in: tile, angle: 90)
let visor = NSBezierPath(roundedRect: NSRect(x: 212, y: 372, width: 600, height: 280), xRadius: 140, yRadius: 140)
NSColor.white.setFill(); visor.fill()
func bar(_ x: CGFloat, _ w: CGFloat, _ c: NSColor) {
    c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: 472, width: w, height: 80), xRadius: 24, yRadius: 24).fill()
}
bar(302, 210, .systemOrange); bar(526, 110, .systemBlue); bar(650, 72, NSColor(white: 0.85, alpha: 1))
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
