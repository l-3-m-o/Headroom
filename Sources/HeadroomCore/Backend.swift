// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

public protocol HeadsetBackend: Sendable {
    func headsets() async throws -> [Headset]
    func apps(on headset: Headset) async throws -> [InstalledApp]
    func uninstall(_ id: String, from headset: Headset) async throws
    func icon(for id: String, on headset: Headset) async throws -> Data
    func readSizes(of ids: [String], on headset: Headset, onEvent: @escaping @Sendable (SizeEvent) -> Void) async throws
    var sizeReaderInstalled: Bool { get }
    func installSizeReader() async throws
}

/// Talks to a real headset: Apple's `devicectl` for apps, pymobiledevice3 for sizes.
public struct LiveBackend: HeadsetBackend {
    let support: URL
    let resources: URL

    public init(support: URL, resources: URL) {
        self.support = support; self.resources = resources
    }

    private var venv: URL { support.appending(path: "size-reader") }
    private var python: String { venv.appending(path: "bin/python").path }
    private var marker: URL { venv.appending(path: "installed-requirements.txt") }
    private var requirements: URL { resources.appending(path: "requirements.txt") }

    // MARK: devicectl

    private func devicectl(_ args: [String], timeout: Int) async throws -> Data {
        let json = FileManager.default.temporaryDirectory.appending(path: "headroom-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        let r = try await Shell.run("/usr/bin/xcrun", ["devicectl"] + args + ["-q", "-t", "\(timeout)", "-j", json.path],
                                    timeout: TimeInterval(timeout + 5))
        guard r.status == 0, let data = try? Data(contentsOf: json) else {
            if r.stderr.contains("unable to find utility") || r.stderr.contains("invalid active developer path") {
                throw HeadroomError("Headroom needs Xcode installed to talk to your headset.")
            }
            throw HeadroomError("Couldn't reach your Vision Pro. Make sure it's awake and on the same Wi-Fi as this Mac.",
                                retryable: true)
        }
        return data
    }

    public func headsets() async throws -> [Headset] {
        try Parse.headsets(await devicectl(["list", "devices"], timeout: 10))
    }

    public func apps(on headset: Headset) async throws -> [InstalledApp] {
        try Parse.apps(await devicectl(["device", "info", "apps", "-d", headset.id, "--include-all-apps"], timeout: 15))
    }

    public func uninstall(_ id: String, from headset: Headset) async throws {
        _ = try await devicectl(["device", "uninstall", "app", "-d", headset.id, id], timeout: 60)
    }

    public func icon(for id: String, on headset: Headset) async throws -> Data {
        let png = FileManager.default.temporaryDirectory.appending(path: "headroom-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: png) }
        _ = try await devicectl(["device", "info", "appIcon", "-d", headset.id, "--app-bundle-id", id,
                                 "--width", "128", "--height", "128", "--destination", png.path], timeout: 15)
        return try Data(contentsOf: png)
    }

    // MARK: sizes

    public var sizeReaderInstalled: Bool {
        guard let wanted = try? Data(contentsOf: requirements), let have = try? Data(contentsOf: marker) else { return false }
        return wanted == have
    }

    public func installSizeReader() async throws {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let made = try await Shell.run("/usr/bin/python3", ["-m", "venv", "--clear", venv.path], timeout: 90)
        guard made.status == 0 else { throw HeadroomError("Couldn't set up the size reader. Is Xcode installed?") }
        let pip = try await Shell.run(python, ["-m", "pip", "install", "-q", "--disable-pip-version-check",
                                               "--no-deps", "--only-binary", ":all:", "--require-hashes",
                                               "-r", requirements.path], timeout: 600)
        guard pip.status == 0 else {
            throw HeadroomError("Couldn't download the size reader. Check your internet connection and try again.")
        }
        // The installer isn't needed again, so don't leave it behind. Harmless if this fails.
        _ = try? await Shell.run(python, ["-m", "pip", "uninstall", "-q", "-y", "setuptools", "pip"], timeout: 60)
        try FileManager.default.copyItem(at: requirements, to: marker)
    }

    public func readSizes(of ids: [String], on headset: Headset,
                          onEvent: @escaping @Sendable (SizeEvent) -> Void) async throws {
        let request = try JSONSerialization.data(withJSONObject: ["udid": headset.id, "ids": ids] as [String: Any])
        let r = try await Shell.run(python, ["-I", "-W", "ignore", resources.appending(path: "read_sizes.py").path],
                                    stdin: request, timeout: 120) { line in
            if let event = Parse.sizeEvent(line) { onEvent(event) }
        }
        guard r.status == 0 else { throw HeadroomError("Couldn't read sizes from your Vision Pro.", retryable: true) }
    }
}
