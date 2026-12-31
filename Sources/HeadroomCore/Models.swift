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

public struct Battery: Hashable, Sendable {
    public let level: Int  // percent
    public let charging: Bool
    public let current: Int?   // mA going into the battery
    public let voltage: Int?   // mV
    public let capacity: Int?  // mAh when full
    public let charger: Int?   // mW it has agreed to supply
    public init(level: Int, charging: Bool, current: Int? = nil, voltage: Int? = nil, capacity: Int? = nil,
                charger: Int? = nil) {
        self.level = level; self.charging = charging; self.current = current
        self.voltage = voltage; self.capacity = capacity; self.charger = charger
    }

    /// Power going into the battery. The charger supplies more, as the headset uses some itself.
    public var watts: Double? {
        guard charging, let current, let voltage, current > 0, voltage > 0 else { return nil }
        return Double(current) * Double(voltage) / 1_000_000
    }

    /// What the charger, cable and headset agreed on, which can be less than the charger's rating.
    public var chargerWatts: Int? {
        guard charging, let charger, charger > 0 else { return nil }
        return Int((Double(charger) / 1000).rounded())
    }

    /// A rough guess: the headset reports its charging speed, not a finish time.
    /// Batteries charge more slowly near full, so everything above 80% is assumed to take half as long again.
    public var timeToFull: TimeInterval? {
        guard charging, level < 100, let current, let capacity, current >= 100, capacity > 0 else { return nil }
        let slow = Double(100 - max(level, 80)), steady = Double(max(80 - level, 0))
        let hours = (steady + slow * 1.5) / 100 * Double(capacity) / Double(current)
        return hours <= 12 ? hours * 3600 : nil
    }
}

public enum SizeEvent: Equatable, Sendable {
    case storage(Storage)
    case battery(Battery)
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
        let total: Int64?, free: Int64?, id: String?, app: Int64?, data: Int64?, complete: Bool?, level: Int?, charging: Bool?, current: Int?, voltage: Int?, capacity: Int?, charger: Int?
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
        case "battery":
            guard let level = l.level, (0...100).contains(level) else { return nil }
            return .battery(Battery(level: level, charging: l.charging ?? false, current: l.current,
                                    voltage: l.voltage, capacity: l.capacity, charger: l.charger))
        case "size":
            guard let id = l.id, let app = l.app, let data = l.data else { return nil }
            return .size(id: id, AppSize(app: app, data: data))
        case "done": return .done(complete: l.complete ?? false)
        default: return nil
        }
    }
}
