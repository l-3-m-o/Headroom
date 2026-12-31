// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import HeadroomCore

final class FakeBackend: HeadsetBackend, @unchecked Sendable {
    var installed: [InstalledApp]
    var stubborn: Set<String> = []       // uninstall reports an error and the app stays
    var liesAboutFailure: Set<String> = []  // uninstall reports an error but the app goes
    var listFailures = 0                 // next N lists fail as "unreachable"
    var failListsAfterUninstall = false
    var uninstalled: [String] = []
    var active = 0, overlapped = false
    var completeSizes = true
    var battery: Battery? = Battery(level: 80, charging: false)
    var sizeReaderInstalled = true

    init(_ apps: [InstalledApp]) { installed = apps }

    private func use<T>(_ work: () throws -> T) async throws -> T {
        active += 1
        if active > 1 { overlapped = true }
        try? await Task.sleep(for: .milliseconds(3))
        defer { active -= 1 }
        return try work()
    }
    func headsets() async throws -> [Headset] { [Headset(id: "U1", name: "Test", osVersion: "27")] }
    func apps(on headset: Headset) async throws -> [InstalledApp] {
        try await use {
            if listFailures > 0 { listFailures -= 1; throw HeadroomError("unreachable", retryable: true) }
            return installed
        }
    }
    func uninstall(_ id: String, from headset: Headset) async throws {
        try await use {
            uninstalled.append(id)
            if failListsAfterUninstall { listFailures = 99 }
            if stubborn.contains(id) { throw HeadroomError("no") }
            installed.removeAll { $0.id == id }
            if liesAboutFailure.contains(id) { throw HeadroomError("timeout") }
        }
    }
    func icon(for id: String, on headset: Headset) async throws -> Data { try await use { Data([1]) } }
    func readSizes(of ids: [String], on headset: Headset, onEvent: @escaping @Sendable (SizeEvent) -> Void) async throws {
        try await use {
            onEvent(.storage(Storage(total: 1000, free: 100 + Int64(uninstalled.count))))
            if let battery { onEvent(.battery(battery)) }
            for (i, id) in ids.enumerated() { onEvent(.size(id: id, AppSize(app: Int64(i + 1), data: 0))) }
            onEvent(.done(complete: completeSizes))
        }
    }
    func installSizeReader() async throws { sizeReaderInstalled = true }
}

@MainActor
final class StoreTests: XCTestCase {
    func app(_ id: String, _ name: String, removable: Bool = true, dev: Bool = false) -> InstalledApp {
        InstalledApp(id: id, name: name, version: "1", removable: removable, builtByDeveloper: dev)
    }
    func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "headroom-test-\(UUID().uuidString)") }
    func make(_ backend: FakeBackend, _ dir: URL? = nil) -> Store {
        Store(backend: backend, folder: dir ?? folder(), retryDelay: .milliseconds(1))
    }
    var sample: [InstalledApp] {
        [app("com.a", "Puzzle"), app("dev.example.p", "Puzzle", dev: true), app("com.b", "Beta"),
         app("com.apple.sys", "System", removable: false)]
    }

    func testRemovesOnlyTheConfirmedApp() async {
        let b = FakeBackend(sample), s = make(b)
        await s.refresh()
        s.selection = ["com.a", "com.b"]
        await s.remove([sample[0]])
        XCTAssertEqual(b.uninstalled, ["com.a"])
        XCTAssertEqual(Set(s.apps.map(\.id)), ["dev.example.p", "com.b"])
        XCTAssertEqual(s.selection, ["com.b"])
        XCTAssertEqual(s.storage?.free, 101)
        XCTAssertEqual(s.notice, .init(text: "Removed Puzzle.", isError: false))
        XCTAssertFalse(s.isBusy)
    }

    func testNeverUninstallsNonRemovableRenamedOrMissingApps() async {
        let b = FakeBackend(sample), s = make(b)
        await s.refresh()
        await s.remove([sample[3], app("com.b", "Other name"), app("com.gone", "Gone")])
        XCTAssertEqual(b.uninstalled, [])
        XCTAssertEqual(s.notice?.isError, true)
    }

    func testReportsWhatReallyHappened() async {
        let b = FakeBackend(sample), s = make(b)
        b.stubborn = ["com.b"]; b.liesAboutFailure = ["com.a"]
        await s.refresh()
        await s.remove([sample[0], sample[2]])
        XCTAssertEqual(b.uninstalled, ["com.a", "com.b"], "each app is tried once, never retried")
        XCTAssertEqual(s.notice?.isError, true)
        XCTAssertTrue(s.notice!.text.contains("Beta"))
        XCTAssertFalse(s.notice!.text.contains("Puzzle"))
    }

    func testDoesNotClaimSuccessWhenResultIsUnknown() async {
        let b = FakeBackend(sample), s = make(b)
        await s.refresh()
        b.failListsAfterUninstall = true
        await s.remove([sample[0]])
        XCTAssertEqual(s.notice?.isError, true)
        XCTAssertTrue(s.notice!.text.contains("before the result could be checked"))
    }

    func testUnreachableBeforeRemovalRemovesNothing() async {
        let b = FakeBackend(sample), s = make(b)
        await s.refresh()
        b.listFailures = 99
        await s.remove([sample[0]])
        XCTAssertEqual(b.uninstalled, [])
        XCTAssertEqual(s.notice?.isError, true)
    }

    func testRetriesWhileConnectionRecovers() async {
        let b = FakeBackend(sample), s = make(b)
        b.listFailures = 3
        await s.refresh()
        XCTAssertNil(s.notice)
        XCTAssertEqual(s.apps.count, 3)
    }

    func testHeadsetIsNeverUsedTwiceAtOnce() async {
        let b = FakeBackend((0..<20).map { app("com.n\($0)", "N\($0)") }), s = make(b)
        await s.refresh()  // icons now load in the background
        await s.remove([b.installed[0]])
        await s.refresh()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(b.overlapped)
        XCTAssertEqual(s.icons.count, 19)
    }

    func testSortFilterSearchDuplicatesAndTotals() async {
        let s = make(FakeBackend(sample))
        await s.refresh()
        XCTAssertEqual(s.visibleApps.map(\.id), ["com.b", "dev.example.p", "com.a"])
        s.sort = .name
        XCTAssertEqual(s.visibleApps.first?.id, "com.b")
        XCTAssertEqual(s.duplicateIDs, ["com.a", "dev.example.p"])
        XCTAssertEqual(s.otherUsed, 1000 - 100 - 6)
        s.filter = .developer
        XCTAssertEqual(s.visibleApps.map(\.id), ["dev.example.p"])
        s.filter = nil; s.search = "bet"
        XCTAssertEqual(s.visibleApps.map(\.id), ["com.b"])
    }

    func testBatteryUpdatesWithEveryCheck() async {
        let b = FakeBackend(sample), s = make(b)
        await s.refresh()
        XCTAssertEqual(s.battery?.level, 80)
        b.battery = Battery(level: 60, charging: true)
        await s.remove([sample[0]])
        XCTAssertEqual(s.battery, Battery(level: 60, charging: true))
        b.battery = nil  // an old level must not pass for a new one
        await s.refresh()
        XCTAssertNil(s.battery)
        XCTAssertNil(s.notice)
    }

    func testTimeLeftCountsDown() async {
        let b = FakeBackend(sample), s = make(b)
        b.battery = Battery(level: 50, charging: true, current: 1000, capacity: 2000)  // 72 minutes
        await s.refresh()
        let checked = s.batteryChecked!
        XCTAssertEqual(s.minutesToFull(at: checked), 75)
        XCTAssertEqual(s.minutesToFull(at: checked + 30 * 60), 45)
        XCTAssertNil(s.minutesToFull(at: checked + 80 * 60))
    }

    func testWatts() {
        XCTAssertEqual(Battery(level: 60, charging: true, current: 1270, voltage: 11_940).watts!, 15.16, accuracy: 0.01)
        XCTAssertNil(Battery(level: 60, charging: false, current: 1270, voltage: 11_940).watts)
        XCTAssertNil(Battery(level: 60, charging: true, current: 1270).watts)
        XCTAssertEqual(Parse.sizeEvent(#"{"event":"battery","level":59,"charging":true,"current":1,"voltage":2,"capacity":3,"charger":4}"#),
                       .battery(Battery(level: 59, charging: true, current: 1, voltage: 2, capacity: 3, charger: 4)))
        XCTAssertEqual(Battery(level: 60, charging: true, charger: 18_000).chargerWatts, 18)
        XCTAssertNil(Battery(level: 60, charging: false, charger: 18_000).chargerWatts)
        XCTAssertNil(Battery(level: 60, charging: true).chargerWatts)
    }

    func testTimeToFull() {
        func minutes(_ level: Int, _ charging: Bool = true, _ current: Int? = 1000) -> Double? {
            Battery(level: level, charging: charging, current: current, capacity: 2000).timeToFull.map { ($0 / 60).rounded() }
        }
        XCTAssertEqual(minutes(50), 72)   // 30% steady + 20% slower
        XCTAssertEqual(minutes(90), 18)
        XCTAssertNil(minutes(100))
        XCTAssertNil(minutes(50, false))
        XCTAssertNil(minutes(50, true, nil))
        XCTAssertNil(minutes(50, true, 0))
        XCTAssertNil(minutes(50, true, -900))
    }

    func testSizesAreRememberedAndPartialReadsAreFlagged() async {
        let dir = folder(), b = FakeBackend(sample)
        await make(b, dir).refresh()
        b.sizeReaderInstalled = false
        let later = make(b, dir)
        await later.refresh()
        XCTAssertEqual(later.sizes["com.b"]?.total, 3)
        b.sizeReaderInstalled = true; b.completeSizes = false
        let partial = make(b, dir)
        await partial.refresh()
        XCTAssertEqual(partial.notice?.isError, true)
    }
}

final class ParseTests: XCTestCase {
    func testKinds() {
        func kind(_ id: String, _ dev: Bool) -> AppKind {
            InstalledApp(id: id, name: "", version: nil, removable: true, builtByDeveloper: dev).kind
        }
        XCTAssertEqual(kind("me.build", true), .developer)
        XCTAssertEqual(kind("com.apple.Maps", false), .apple)
        XCTAssertEqual(kind("com.shop.game", false), .appStore)
    }

    func testOnlyPairedPhysicalHeadsetsAreListed() throws {
        func device(_ id: String, _ platform: String, _ reality: String, _ pairing: String) -> String {
            #"{"deviceProperties":{"name":"\#(id)"},"hardwareProperties":{"platform":"\#(platform)","udid":"\#(id)","reality":"\#(reality)"},"connectionProperties":{"pairingState":"\#(pairing)"}}"#
        }
        let list = [device("A", "visionOS", "physical", "paired"), device("B", "iOS", "physical", "paired"),
                    device("C", "visionOS", "virtual", "paired"), device("D", "visionOS", "physical", "unpaired")]
        let json = #"{"result":{"devices":[\#(list.joined(separator: ","))]}}"#
        XCTAssertEqual(try Parse.headsets(Data(json.utf8)).map(\.id), ["A"])
    }

    func testSizeEvents() {
        XCTAssertEqual(Parse.sizeEvent(#"{"event":"storage","total":10,"free":3}"#), .storage(Storage(total: 10, free: 3)))
        XCTAssertEqual(Parse.sizeEvent(#"{"event":"size","id":"a","app":1,"data":2}"#), .size(id: "a", AppSize(app: 1, data: 2)))
        XCTAssertEqual(Parse.sizeEvent(#"{"event":"done","complete":false,"error":"x"}"#), .done(complete: false))
        XCTAssertEqual(Parse.sizeEvent(#"{"event":"battery","level":59,"charging":true}"#), .battery(Battery(level: 59, charging: true)))
        XCTAssertNil(Parse.sizeEvent(#"{"event":"battery","level":400}"#))
        XCTAssertNil(Parse.sizeEvent("a stray warning"))
    }

    func testIconFileNamesStayInsideTheFolder() {
        XCTAssertEqual(Store.fileName("../a/b"), ".._a_b")
    }
}

final class ShellTests: XCTestCase {
    func testLinesInputAndTimeout() async throws {
        nonisolated(unsafe) var lines: [String] = []
        let r = try await Shell.run("/bin/cat", [], stdin: Data("one\ntwo\n".utf8), timeout: 5) { lines.append($0) }
        XCTAssertEqual(r.status, 0)
        XCTAssertEqual(lines, ["one", "two"])
        let slow = try await Shell.run("/bin/sleep", ["20"], timeout: 0.3)
        XCTAssertTrue(slow.timedOut)
        XCTAssertNotEqual(slow.status, 0)
    }

    /// A finished command must always be noticed, however many run back to back.
    func testManyQuickCommandsNeverHang() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    for _ in 0..<250 {
                        let r = try await Shell.run("/usr/bin/true", [], timeout: 10)
                        XCTAssertEqual(r.status, 0)
                    }
                }
            }
            try await group.waitForAll()
        }
    }
}
