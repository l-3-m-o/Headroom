// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation

/// Only one operation may use the headset connection at a time.
actor Turnstile {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func enter() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func leave() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
}

@MainActor @Observable
public final class Store {
    public enum Phase: Equatable {
        case idle, connecting, measuring, settingUp
        case removing(name: String, index: Int, count: Int)
    }
    public enum Sort: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name"
        public var id: String { rawValue }
    }
    public struct Notice: Equatable {
        public let text: String
        public let isError: Bool
    }
    struct Cache: Codable { var storage: Storage?; var sizes: [String: AppSize] }

    public private(set) var phase: Phase = .idle
    public private(set) var headsets: [Headset] = []
    public private(set) var headset: Headset?
    public private(set) var allApps: [InstalledApp] = []
    public private(set) var sizes: [String: AppSize] = [:]
    public private(set) var storage: Storage?
    /// Cleared if the latest check couldn't read it, so an old level never passes for a new one.
    public private(set) var battery: Battery?
    public private(set) var batteryChecked: Date?
    /// Estimated minutes until full, rounded up to five. Counts down from the last check without contacting the headset.
    public func minutesToFull(at now: Date) -> Int? {
        guard let batteryChecked, let wait = battery?.timeToFull else { return nil }
        let left = wait - max(0, now.timeIntervalSince(batteryChecked))
        return left > 0 ? Int((left / 300).rounded(.up)) * 5 : nil
    }
    public private(set) var icons: [String: URL] = [:]
    public private(set) var sizeReaderInstalled: Bool
    public var notice: Notice?
    public var selection: Set<String> = []
    public var search = ""
    public var filter: AppKind?
    public var sort: Sort = .size

    private let backend: HeadsetBackend
    private let folder: URL
    private let retryDelay: Duration
    private let turnstile = Turnstile()
    private var iconTask: Task<Void, Never>?

    public init(backend: HeadsetBackend, folder: URL, retryDelay: Duration = .seconds(4)) {
        self.backend = backend; self.folder = folder; self.retryDelay = retryDelay
        sizeReaderInstalled = backend.sizeReaderInstalled
    }

    // MARK: Derived

    public var isBusy: Bool { phase != .idle }
    /// Apps the user could remove. Built-in system parts are never shown.
    public var apps: [InstalledApp] { allApps.filter(\.removable) }
    public var kinds: [AppKind] { AppKind.allCases.filter { kind in apps.contains { $0.kind == kind } } }

    public var visibleApps: [InstalledApp] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return apps
            .filter { filter == nil || $0.kind == filter }
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { a, b in
                if sort == .size {
                    let x = sizes[a.id]?.total ?? -1, y = sizes[b.id]?.total ?? -1
                    if x != y { return x > y }
                }
                let order = a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.id < b.id : order == .orderedAscending
            }
    }

    public var selectedApps: [InstalledApp] {
        apps.filter { selection.contains($0.id) }.sorted { (sizes[$0.id]?.total ?? 0) > (sizes[$1.id]?.total ?? 0) }
    }

    public func size(of apps: [InstalledApp]) -> Int64 { apps.reduce(0) { $0 + (sizes[$1.id]?.total ?? 0) } }
    public func size(of kind: AppKind) -> Int64 { size(of: apps.filter { $0.kind == kind }) }

    public var otherUsed: Int64 {
        guard let storage else { return 0 }
        return max(0, storage.total - storage.free - size(of: apps))
    }

    public var duplicateIDs: Set<String> {
        Set(Dictionary(grouping: apps) { $0.name.lowercased() }.values.filter { $0.count > 1 }.joined().map(\.id))
    }

    // MARK: Actions

    public func refresh() async {
        guard !isBusy else { return }
        notice = nil
        phase = .connecting
        let started = Date.now
        defer {
            if let checked = batteryChecked, checked < started { battery = nil; batteryChecked = nil }
            phase = .idle
        }
        iconTask?.cancel()
        do {
            let found = try await exclusive { try await self.retrying { try await self.backend.headsets() } }
            headsets = found
            guard let target = found.first(where: { $0.id == headset?.id }) ?? found.first else {
                headset = nil; allApps = []; sizes = [:]; storage = nil; selection = []
                throw HeadroomError("No paired Vision Pro found. Pair it with this Mac in Xcode, under Window > Devices and Simulators.")
            }
            if target.id != headset?.id || allApps.isEmpty { loadCache(for: target) }
            headset = target
            setApps(try await exclusive { try await self.list(target) })
            if sizeReaderInstalled { await measure(allApps.map(\.id), on: target) }
            loadIcons(for: target)
        } catch { fail(error) }
    }

    public func choose(_ id: String) async {
        guard !isBusy, id != headset?.id, let next = headsets.first(where: { $0.id == id }) else { return }
        headset = next; battery = nil; batteryChecked = nil; allApps = []; selection = []; icons = [:]
        loadCache(for: next)
        await refresh()
    }

    public func setUpSizes() async {
        guard !isBusy else { return }
        notice = nil
        phase = .settingUp
        do {
            try await backend.installSizeReader()
            sizeReaderInstalled = true
            phase = .idle
            await refresh()
        } catch { phase = .idle; fail(error) }
    }

    /// Removes exactly the apps the user confirmed.
    public func remove(_ confirmed: [InstalledApp]) async {
        guard !isBusy, let headset, !confirmed.isEmpty else { return }
        notice = nil
        phase = .connecting
        defer { phase = .idle }
        do {
            let gone: [InstalledApp] = try await exclusive {
                // Check against a fresh list, so a stale window can never remove the wrong thing.
                let before = try await self.list(headset)
                let targets = confirmed.filter { app in
                    before.contains { $0.id == app.id && $0.name == app.name && $0.removable }
                }
                for (index, app) in targets.enumerated() {
                    self.phase = .removing(name: app.name, index: index + 1, count: targets.count)
                    // Not retried: the fresh list below shows what really happened.
                    try? await self.backend.uninstall(app.id, from: headset)
                }
                self.phase = .connecting
                let after: [InstalledApp]
                do { after = try await self.list(headset) } catch {
                    throw HeadroomError("Lost the connection before the result could be checked. Refresh to see what was removed.")
                }
                self.setApps(after)
                return targets.filter { app in !after.contains { $0.id == app.id } }
            }
            let kept = confirmed.filter { app in allApps.contains { $0.id == app.id } }
            if sizeReaderInstalled, !gone.isEmpty { await measure([], on: headset) }
            if !kept.isEmpty {
                notice = Notice(text: "Couldn't remove \(kept.map(\.name).formatted()). Try again in a moment.", isError: true)
            } else if gone.count == 1 {
                notice = Notice(text: "Removed \(gone[0].name).", isError: false)
            } else if !gone.isEmpty {
                notice = Notice(text: "Removed \(gone.count) apps.", isError: false)
            } else {
                notice = Notice(text: "Those apps were already gone.", isError: false)
            }
        } catch { fail(error) }
    }

    // MARK: Helpers

    private func setApps(_ apps: [InstalledApp]) {
        allApps = apps
        let ids = Set(apps.map(\.id))
        selection.formIntersection(ids)
        sizes = sizes.filter { ids.contains($0.key) }
        if let filter, !kinds.contains(filter) { self.filter = nil }
        saveCache()
    }

    private func list(_ headset: Headset) async throws -> [InstalledApp] {
        try await retrying { try await self.backend.apps(on: headset) }
    }

    private func measure(_ ids: [String], on headset: Headset) async {
        phase = .measuring
        let started = Date.now
        let (events, feed) = AsyncStream.makeStream(of: SizeEvent.self)
        let consumer = Task { @MainActor in
            var complete = false
            for await event in events {
                switch event {
                case .storage(let s): storage = s
                case .battery(let b): battery = b; batteryChecked = .now
                case .size(let id, let size): sizes[id] = size
                case .done(let c): complete = c
                }
            }
            return complete
        }
        try? await exclusive { try await self.backend.readSizes(of: ids, on: headset) { feed.yield($0) } }
        feed.finish()
        let complete = await consumer.value
        if let checked = batteryChecked, checked < started { battery = nil; batteryChecked = nil }
        if !complete {
            notice = Notice(text: "Some sizes couldn't be updated. Refresh to try again.", isError: true)
        }
        saveCache()
    }

    private func loadIcons(for headset: Headset) {
        let dir = folder.appending(path: "icons")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var missing: [(String, URL)] = []
        for app in visibleApps + apps where icons[app.id] == nil {
            let file = dir.appending(path: Self.fileName(app.id) + ".png")
            if FileManager.default.fileExists(atPath: file.path) { icons[app.id] = file }
            else if !missing.contains(where: { $0.0 == app.id }) { missing.append((app.id, file)) }
        }
        iconTask = Task {
            var failures = 0
            for (id, file) in missing {
                if Task.isCancelled || failures >= 5 { return }
                // One turn per icon, so a removal never waits for the whole batch.
                if let png = try? await exclusive({ try await self.backend.icon(for: id, on: headset) }),
                   (try? png.write(to: file, options: .atomic)) != nil {
                    icons[id] = file
                    failures = 0
                } else {
                    failures += 1
                    try? await Task.sleep(for: retryDelay)
                }
            }
        }
    }

    private func exclusive<T>(_ work: @MainActor () async throws -> T) async throws -> T {
        await turnstile.enter()
        do {
            let value = try await work()
            await turnstile.leave()
            return value
        } catch {
            await turnstile.leave()
            throw error
        }
    }

    /// Reading sizes briefly displaces Apple's own connection, so early failures are normal.
    private func retrying<T>(_ work: @MainActor () async throws -> T) async throws -> T {
        var attempt = 1
        while true {
            do { return try await work() } catch let error as HeadroomError where error.retryable && attempt < 5 {
                attempt += 1
                try await Task.sleep(for: retryDelay)
            }
        }
    }

    private func fail(_ error: Error) {
        notice = Notice(text: error.localizedDescription, isError: true)
    }

    nonisolated static func fileName(_ id: String) -> String {
        String(id.map { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) ? $0 : "_" })
    }

    private func cacheFile(_ headset: Headset) -> URL {
        folder.appending(path: "sizes-\(Self.fileName(headset.id)).json")
    }
    private func loadCache(for headset: Headset) {
        let cache = (try? Data(contentsOf: cacheFile(headset))).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) }
        storage = cache?.storage
        sizes = cache?.sizes ?? [:]
    }
    private func saveCache() {
        guard let headset else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Cache(storage: storage, sizes: sizes)).write(to: cacheFile(headset), options: .atomic)
    }
}
