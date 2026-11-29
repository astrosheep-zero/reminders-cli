import Foundation
import RuntimeShim

/// Wire limits include a small envelope allowance; limits are not caller-increasable.
public enum RuntimeLimits {
    /// Admits a 16 MiB raw image after base64 expansion inside Codable JSON (~21.34 MiB).
    public static let payloadBytes = 24 * 1024 * 1024
    public static let diagnosticBytes = 64 * 1024
    fileprivate static let base64Bytes = ((payloadBytes + 2) / 3) * 4
    public static let frameBytes = base64Bytes + 1024
    public static let defaultDeadline: TimeInterval = 30
    public static let setupDeadline: TimeInterval = 120
}

public enum RuntimeIssue: Error, Equatable, Sendable {
    case invalidConfiguration
    case oversizedPayload
    case spawnRefused(code: Int32, disclaim: Bool)
    case buildMismatch
    case invalidFrame
    case unexpectedFrame
    case truncatedOutput
    case io(code: Int32)
    case deadline
    case cancelled
    case workerExited
}

public enum SandboxState: String, Sendable {
    case sandboxed, notSandboxed, unknown

    /// Best effort process sandbox observation, never a Reminders permission check.
    public static var current: SandboxState {
        switch rr_sandbox_state() {
        case 0: .notSandboxed
        case 1: .sandboxed
        default: .unknown
        }
    }
}

/// Safe to share between the executing thread and a cancellation source.
public final class RuntimeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.withLock { value = true } }
    public var isCancelled: Bool { lock.withLock { value } }
}

/// All bytes are opaque to Runtime. A final result requires a valid stdout stream.
public struct RuntimeReply: Sendable {
    public enum Outcome: Equatable, Sendable {
        case result(Data)
        case failed(RuntimeIssue)
        case outcomeUnknown(RuntimeIssue)
    }
    public let outcome: Outcome
    public let diagnostics: Data
    public let diagnosticsTruncated: Bool
    /// The worker's pre-save marker was observed; retained even with an opaque final result.
    public let mutationStarted: Bool
    /// Protocol/transport issue even when `outcome` contains an authoritative result.
    public let issue: RuntimeIssue?
    public let exitStatus: Int32?
    public let processID: Int32?
    /// The stop path entered the 100 ms termination grace; false when exit preceded it.
    public let waitedForTerminationGrace: Bool
}

enum Frame {
    case hello(String), request(String), mutationStarted, result(String)

    static func decode(_ data: Data) throws -> Frame {
        guard data.count <= RuntimeLimits.frameBytes,
              let object = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw RuntimeIssue.invalidFrame
        }
        // Dictionaries collapse duplicate keys. For an object of strings, counting
        // colons outside strings detects duplicates, including escaped spellings.
        var quoted = false
        var escaped = false
        var fields = 0
        for byte in data {
            if quoted {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
            } else if byte == 34 { quoted = true }
            else if byte == 58 { fields += 1 }
        }
        guard fields == object.count else { throw RuntimeIssue.invalidFrame }
        switch (object["type"], fields, object["buildID"], object["payload"]) {
        case ("hello", 2, let id?, nil): return .hello(id)
        case ("request", 2, nil, let payload?): return .request(payload)
        case ("result", 2, nil, let payload?): return .result(payload)
        case ("mutationStarted", 1, nil, nil): return .mutationStarted
        default: throw RuntimeIssue.invalidFrame
        }
    }

    func line() throws -> Data {
        let object: [String: String] = switch self {
        case .hello(let id): ["type": "hello", "buildID": id]
        case .request(let payload): ["type": "request", "payload": payload]
        case .result(let payload): ["type": "result", "payload": payload]
        case .mutationStarted: ["type": "mutationStarted"]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        var data = try encoder.encode(object)
        guard data.count <= RuntimeLimits.frameBytes else { throw RuntimeIssue.oversizedPayload }
        data.append(10)
        return data
    }

    // Check payload bytes only after the endpoint accepts the frame's direction and phase.
    static func bytes(_ payload: String) throws -> Data {
        guard payload.utf8.count <= RuntimeLimits.base64Bytes,
              let data = Data(base64Encoded: payload), data.count <= RuntimeLimits.payloadBytes else {
            throw RuntimeIssue.invalidFrame
        }
        return data
    }
}

/// Incremental bounded line parser; never accumulates an unbounded stdout stream.
struct Lines {
    private var pending = Data()
    var hasPartial: Bool { !pending.isEmpty }

    mutating func append(_ bytes: Data, consume: (Data) throws -> Void) throws {
        var start = bytes.startIndex
        while start < bytes.endIndex {
            let end = bytes[start...].firstIndex(of: 10) ?? bytes.endIndex
            guard pending.count + (end - start) <= RuntimeLimits.frameBytes else {
                throw RuntimeIssue.oversizedPayload
            }
            pending.append(bytes[start..<end])
            if end == bytes.endIndex { break }
            let line = pending
            pending = Data()
            try consume(line)
            start = end + 1
        }
    }
}
