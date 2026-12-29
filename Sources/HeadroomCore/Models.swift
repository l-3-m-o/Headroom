// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public struct Headset: Identifiable, Hashable, Sendable {
    public let id: String  // UDID
    public let name: String
    public let osVersion: String?

    public init(id: String, name: String, osVersion: String?) {
        self.id = id; self.name = name; self.osVersion = osVersion
    }
}

public enum AppKind: String, CaseIterable, Identifiable, Sendable {
    /// `developer` is anything installed from a Mac rather than the App Store.
    case developer = "Developer", appStore = "App Store", apple = "Apple"
    public var id: String { rawValue }
}

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public let id: String  // bundle identifier
    public let name: String
    public let version: String?
    public let removable: Bool
    public let builtByDeveloper: Bool

    public init(id: String, name: String, version: String?, removable: Bool, builtByDeveloper: Bool) {
        self.id = id; self.name = name; self.version = version
        self.removable = removable; self.builtByDeveloper = builtByDeveloper
    }

    public var kind: AppKind {
        if id.hasPrefix("com.apple.") { return .apple }
        return builtByDeveloper ? .developer : .appStore
    }
}

public struct AppSize: Codable, Hashable, Sendable {
    public let app: Int64
    public let data: Int64
    public var total: Int64 { app + data }
    public init(app: Int64, data: Int64) { self.app = app; self.data = data }
}

public struct Storage: Codable, Hashable, Sendable {
    public let total: Int64
    public let free: Int64
    public init(total: Int64, free: Int64) { self.total = total; self.free = free }
}

public enum SizeEvent: Equatable, Sendable {
    case storage(Storage)
    case size(id: String, AppSize)
    case done(complete: Bool)
}

public struct HeadroomError: LocalizedError, Equatable, Sendable {
    public let message: String
    /// The headset may just be asleep or reconnecting, so trying again is worthwhile.
    public let retryable: Bool
    public var errorDescription: String? { message }
    public init(_ message: String, retryable: Bool = false) {
        self.message = message; self.retryable = retryable
    }
}

// MARK: - Parsing

public enum Parse {
    private struct Envelope<R: Decodable>: Decodable { let result: R }
    private struct Devices: Decodable { let devices: [Device] }
    private struct Device: Decodable {
        struct Props: Decodable { let name: String?; let osVersionNumber: String? }
        struct Hardware: Decodable { let platform: String?; let udid: String?; let reality: String? }
        struct Connection: Decodable { let pairingState: String? }
        let deviceProperties: Props?
        let hardwareProperties: Hardware?
        let connectionProperties: Connection?
    }
    private struct Apps: Decodable { let apps: [App] }
    private struct App: Decodable {
        let bundleIdentifier: String
        let name: String?
        let version: String?
        let removable: Bool?
        let builtByDeveloper: Bool?
    }
    private struct Line: Decodable {
        let event: String
        let total: Int64?, free: Int64?, id: String?, app: Int64?, data: Int64?, complete: Bool?
    }

    public static func headsets(_ json: Data) throws -> [Headset] {
        try JSONDecoder().decode(Envelope<Devices>.self, from: json).result.devices.compactMap {
            guard $0.hardwareProperties?.platform == "visionOS",
                  $0.hardwareProperties?.reality != "virtual",
                  $0.connectionProperties?.pairingState == "paired",
                  let udid = $0.hardwareProperties?.udid else { return nil }
            return Headset(id: udid, name: $0.deviceProperties?.name ?? "Apple Vision Pro",
                           osVersion: $0.deviceProperties?.osVersionNumber)
        }
    }

    public static func apps(_ json: Data) throws -> [InstalledApp] {
        try JSONDecoder().decode(Envelope<Apps>.self, from: json).result.apps.map {
            InstalledApp(id: $0.bundleIdentifier, name: $0.name ?? $0.bundleIdentifier, version: $0.version,
                         removable: $0.removable ?? false, builtByDeveloper: $0.builtByDeveloper ?? false)
        }
    }

    public static func sizeEvent(_ line: String) -> SizeEvent? {
        guard let l = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)) else { return nil }
        switch l.event {
        case "storage":
            guard let total = l.total, let free = l.free else { return nil }
            return .storage(Storage(total: total, free: free))
        case "size":
            guard let id = l.id, let app = l.app, let data = l.data else { return nil }
            return .size(id: id, AppSize(app: app, data: data))
        case "done": return .done(complete: l.complete ?? false)
        default: return nil
        }
    }
}
