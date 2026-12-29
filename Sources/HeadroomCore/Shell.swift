// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct ShellResult: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

enum Shell {
    static func run(_ tool: String, _ args: [String], stdin: Data? = nil, timeout: TimeInterval,
                    onLine: (@Sendable (String) -> Void)? = nil) async throws -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let out = Pipe(), err = Pipe(), input = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = input
        // Not waitUntilExit(): off the main thread it can miss the exit and wait forever.
        let exited = DispatchGroup()
        exited.enter()
        process.terminationHandler = { _ in exited.leave() }
        do { try process.run() } catch { exited.leave(); throw error }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let timedOut = Flag()
                let stop = DispatchWorkItem {
                    guard process.isRunning else { return }
                    timedOut.set()
                    process.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)

                nonisolated(unsafe) var errData = Data()
                let group = DispatchGroup()
                DispatchQueue.global().async(group: group) {
                    errData = err.fileHandleForReading.readDataToEndOfFile()
                }
                if let stdin { try? input.fileHandleForWriting.write(contentsOf: stdin) }
                try? input.fileHandleForWriting.close()

                var all = Data(), pending = Data()
                while true {
                    let chunk = out.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    all.append(chunk)
                    guard let onLine else { continue }
                    pending.append(chunk)
                    while let newline = pending.firstIndex(of: 10) {
                        onLine(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                        pending = Data(pending[pending.index(after: newline)...])
                    }
                }
                exited.wait()
                group.wait()
                stop.cancel()
                continuation.resume(returning: ShellResult(
                    status: process.terminationStatus, stdout: String(decoding: all, as: UTF8.self),
                    stderr: String(decoding: errData, as: UTF8.self), timedOut: timedOut.isSet))
            }
        }
    }
}
