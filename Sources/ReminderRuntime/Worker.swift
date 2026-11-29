import Foundation
import RuntimeShim

/// A worker owns one channel and must exit after finish (or any thrown error).
/// Use stdout exclusively for this protocol; send native diagnostics to stderr.
public final class WorkerChannel: @unchecked Sendable {
    private let lock = NSLock()
    private let input: Int32
    private let output: Int32
    private enum State { case announced, requested, mutating, finished, broken }
    private var state = State.announced

    /// Announces the build before reading any command. Descriptors are borrowed, not closed.
    public init(buildID: String, input: Int32 = 0, output: Int32 = 1) throws {
        guard validBuildID(buildID) else { throw RuntimeIssue.invalidConfiguration }
        self.input = input
        self.output = output
        try write(.hello(buildID))
    }

    /// Reads exactly one bounded request line and requires EOF after it.
    /// RuntimeClient closes stdin after sending the line; a second request is forbidden.
    public func readRequest() throws -> Data {
        try transition(from: [.announced], to: .requested) {
            var parser = Lines()
            var request: Data?
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                var error: Int32 = 0
                let count = rr_read(input, &buffer, buffer.count, &error)
                if count == -1 { continue }
                if count < 0 { throw RuntimeIssue.io(code: error) }
                if count == 0 {
                    guard !parser.hasPartial, let request else { throw RuntimeIssue.truncatedOutput }
                    return request
                }
                try parser.append(Data(buffer.prefix(count))) { line in
                    guard request == nil, case .request(let payload) = try Frame.decode(line) else {
                        throw RuntimeIssue.unexpectedFrame
                    }
                    request = try Frame.bytes(payload)
                }
            }
        }
    }

    /// Call synchronously immediately before the first actual save. On error, DO NOT save.
    /// Idempotent for subsequent Core callbacks in this same one-shot operation.
    public func mutationStarted() throws {
        try transition(from: [.requested, .mutating], to: .mutating) {
            if state == .requested { try write(.mutationStarted) }
        }
    }

    /// Opaque result may encode Core success, failure, or partial/unknown evidence.
    /// A throwing oversized-result/write failure after mutation must not be reported as no-write.
    public func finish(result: Data) throws {
        try transition(from: [.requested, .mutating], to: .finished) {
            guard result.count <= RuntimeLimits.payloadBytes else { throw RuntimeIssue.oversizedPayload }
            try write(.result(result.base64EncodedString()))
        }
    }

    private func transition<T>(from allowed: [State], to next: State, _ action: () throws -> T) throws -> T {
        try lock.withLock {
            guard allowed.contains(state) else { throw RuntimeIssue.unexpectedFrame }
            do {
                let result = try action()
                state = next
                return result
            } catch {
                state = .broken
                throw error
            }
        }
    }

    private func write(_ frame: Frame) throws {
        let data = try frame.line()
        let error = data.withUnsafeBytes { rr_write_all(output, $0.baseAddress!, data.count) }
        if error != 0 { throw RuntimeIssue.io(code: error) }
    }
}
