// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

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
    public func icon(for id: String, on headset: Headset) async throws -> Data { throw HeadroomError("No icon") }
    public func readSizes(of ids: [String], on headset: Headset,
                          onEvent: @escaping @Sendable (SizeEvent) -> Void) async throws {
        try await Task.sleep(for: delay)
        let now = snapshot()
        onEvent(.storage(Storage(total: total, free: total - system - now.reduce(0) { $0 + $1.1.total })))
        for (app, size) in now where ids.contains(app.id) { onEvent(.size(id: app.id, size)) }
        onEvent(.done(complete: true))
    }
    public func installSizeReader() async throws {}
}
