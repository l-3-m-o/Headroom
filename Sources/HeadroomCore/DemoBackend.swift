// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// A pretend headset, for trying the app without touching a real one.
public final class DemoBackend: HeadsetBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var installed: [(InstalledApp, AppSize)]
    private let total: Int64 = 255_400_000_000
    private let system: Int64 = 58_000_000_000
    private let delay: Duration
    public var sizeReaderInstalled: Bool { true }

    public init(delay: Duration = .milliseconds(400)) {
        self.delay = delay
        func app(_ id: String, _ name: String, _ app: Double, _ data: Double, dev: Bool = false) -> (InstalledApp, AppSize) {
            (InstalledApp(id: id, name: name, version: "1.0", removable: true, builtByDeveloper: dev),
             AppSize(app: Int64(app * 1e9), data: Int64(data * 1e9)))
        }
        installed = [
            app("dev.example.canyon", "Canyon Run", 0.4, 72.9, dev: true),
            app("dev.example.escape", "Escape Lab", 0.2, 17.0, dev: true),
            app("dev.example.golf", "Pocket Golf", 0.2, 15.4, dev: true),
            app("dev.example.puzzle", "Puzzle Rooms", 0.2, 6.0, dev: true),
            app("com.example.puzzle", "Puzzle Rooms", 1.4, 0),
            app("com.example.studio", "Splat Workshop", 2.7, 2.6),
            app("com.example.dungeon", "Tabletop Dungeon", 3.8, 0),
            app("com.example.video", "Cinema", 0.2, 1.1),
            app("com.example.build", "My Test Build", 0.1, 0, dev: true),
            app("com.apple.Numbers", "Numbers", 0.6, 0),
            app("com.apple.mobilenotes", "Notes", 0.01, 0.02),
        ]
    }

    private func snapshot() -> [(InstalledApp, AppSize)] { lock.withLock { installed } }

    public func headsets() async throws -> [Headset] {
        [Headset(id: "DEMO", name: "Demo Vision Pro", osVersion: "27.3")]
    }
    public func apps(on headset: Headset) async throws -> [InstalledApp] {
        try await Task.sleep(for: delay)
        return snapshot().map(\.0)
    }
    public func uninstall(_ id: String, from headset: Headset) async throws {
        try await Task.sleep(for: delay)
        lock.withLock { installed.removeAll { $0.0.id == id } }
    }
    public func icon(for id: String, on headset: Headset) async throws -> Data {
        let (symbol, color) = Self.icons[id] ?? ("app.fill", .systemGray)
        return try await MainActor.run { try Self.draw(symbol, color) }
    }

    private static let icons: [String: (String, NSColor)] = [
        "dev.example.canyon": ("mountain.2.fill", .systemOrange),
        "dev.example.escape": ("key.fill", .systemRed),
        "dev.example.golf": ("figure.golf", .systemGreen),
        "dev.example.puzzle": ("puzzlepiece.fill", .systemPurple),
        "com.example.puzzle": ("puzzlepiece.fill", .systemIndigo),
        "com.example.studio": ("paintbrush.pointed.fill", .systemPink),
        "com.example.dungeon": ("dice.fill", .systemBrown),
        "com.example.video": ("film.fill", .systemBlue),
        "com.example.build": ("hammer.fill", .systemGray),
        "com.apple.Numbers": ("tablecells.fill", .systemGreen),
        "com.apple.mobilenotes": ("note.text", .systemYellow),
    ]

    @MainActor private static func draw(_ symbol: String, _ color: NSColor) throws -> Data {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                  .withSymbolConfiguration(.init(pointSize: 100, weight: .medium)
                      .applying(.init(paletteColors: [.white]))) else { throw HeadroomError("No icon") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let square = NSRect(x: 0, y: 0, width: 256, height: 256)
        NSGradient(starting: color.blended(withFraction: 0.35, of: .black) ?? color, ending: color)?.draw(in: square, angle: 90)
        glyph.draw(in: NSRect(x: 128 - glyph.size.width / 2, y: 128 - glyph.size.height / 2,
                              width: glyph.size.width, height: glyph.size.height))
        guard let png = rep.representation(using: .png, properties: [:]) else { throw HeadroomError("No icon") }
        return png
    }
    public func readSizes(of ids: [String], on headset: Headset,
                          onEvent: @escaping @Sendable (SizeEvent) -> Void) async throws {
        try await Task.sleep(for: delay)
        let now = snapshot()
        onEvent(.storage(Storage(total: total, free: total - system - now.reduce(0) { $0 + $1.1.total })))
        onEvent(.battery(Battery(level: 76, charging: true, current: 1270, voltage: 11_940, capacity: 2910, charger: 18_000)))
        for (app, size) in now where ids.contains(app.id) { onEvent(.size(id: app.id, size)) }
        onEvent(.done(complete: true))
    }
    public func installSizeReader() async throws {}
}
