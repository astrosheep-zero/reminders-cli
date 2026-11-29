import Foundation
import RuntimeShim

/// One process per call. No retries, native permission queries, or Core dependency.
public struct RuntimeClient: Sendable {
    public let executable: URL?
    public let arguments: [String]

    /// Nil executable means the canonical path of the running executable.
    /// Injection changes only the executable/arguments, never the disclaim requirement.
    public init(executable: URL? = nil, arguments: [String] = ["--worker"]) {
        self.executable = executable
        self.arguments = arguments
    }

    public func execute(
        request: Data, buildID: String,
        deadline: TimeInterval = RuntimeLimits.defaultDeadline,
        cancellation: RuntimeCancellation? = nil
    ) -> RuntimeReply {
        let start = ProcessInfo.processInfo.systemUptime
        func refusal(_ issue: RuntimeIssue) -> RuntimeReply {
            RuntimeReply(outcome: .failed(issue), diagnostics: Data(), diagnosticsTruncated: false,
                         mutationStarted: false, issue: issue, exitStatus: nil, processID: nil,
                         waitedForTerminationGrace: false)
        }
        guard validBuildID(buildID), deadline.isFinite, deadline > 0,
              arguments.allSatisfy({ !$0.utf8.contains(0) }) else {
            return refusal(.invalidConfiguration)
        }
        guard request.count <= RuntimeLimits.payloadBytes else { return refusal(.oversizedPayload) }
        if cancellation?.isCancelled == true { return refusal(.cancelled) }
        let path: String
        if let executable {
            guard executable.isFileURL else { return refusal(.invalidConfiguration) }
            path = executable.resolvingSymlinksInPath().path
        } else {
            guard let resolved = rr_executable_path() else { return refusal(.invalidConfiguration) }
            path = String(cString: resolved)
            rr_free(resolved)
        }
        guard !path.utf8.contains(0), path.hasPrefix("/") else { return refusal(.invalidConfiguration) }
        let environment = ProcessInfo.processInfo.environment
            .filter { !$0.key.hasPrefix("DYLD_") }
            .map { "\($0.key)=\($0.value)" }
        var child = rr_child()
        var disclaim: Int32 = 0
        let code = withCStringArray([path] + arguments) { argv in
            withCStringArray(environment) { env in
                rr_spawn(path, argv, env, &child, &disclaim)
            }
        }
        guard code == 0 else { return refusal(.spawnRefused(code: code, disclaim: disclaim != 0)) }
        var session = Session(buildID: buildID, request: request)
        return session.run(child, until: start + deadline, cancellation: cancellation)
    }
}

func validBuildID(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 128 && !value.utf8.contains(0)
}

private func withCStringArray<T>(_ values: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> T) -> T {
    let storage = values.map { value -> UnsafeMutablePointer<CChar> in
        let bytes = Array(value.utf8CString)
        let pointer = UnsafeMutablePointer<CChar>.allocate(capacity: bytes.count)
        pointer.initialize(from: bytes, count: bytes.count)
        return pointer
    }
    defer { storage.forEach { $0.deallocate() } }
    return (storage.map(Optional.some) + [nil]).withUnsafeBufferPointer { body($0.baseAddress!) }
}

private struct Session {
    let buildID: String
    let request: Data
    var dispatched = false
    var mutation = false
    var result: Data?
    var issue: RuntimeIssue?
    var diagnostics = Data()
    var diagnosticsTruncated = false
    var outbound: Data?
    var written = 0
    var parsing = true

    mutating func run(_ child: rr_child, until end: TimeInterval, cancellation: RuntimeCancellation?) -> RuntimeReply {
        var input = child.input_fd
        var output = child.output_fd
        var diagnostic = child.error_fd
        var status: Int32?
        var lines = Lines()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var closedWaits = 0
        while issue == nil {
            if cancellation?.isCancelled == true { issue = .cancelled; break }
            let remaining = end - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { issue = .deadline; break }
            var observedStatus: Int32 = 0
            let exited = rr_reap(child.pid, &observedStatus)
            if exited < 0 { issue = .io(code: 10); break }
            if exited == 1 {
                status = observedStatus
                // Descendants may still hold the pipes open after the worker exits.
                // Stop the group now, then drain its already committed output below.
                break
            }
            if input < 0 && output < 0 && diagnostic < 0 {
                // Every pipe is closed, so a natural exit follows within a moment. Yield
                // briefly for rr_reap instead of a blind poll sleep that would either
                // idle 20ms or preempt the child into rr_stop's 100ms grace.
                if closedWaits == 50 { break }
                closedWaits += 1
                usleep(useconds_t(min(remaining, 0.001) * 1_000_000))
                continue
            }
            var ready: Int32 = 0
            let polling = rr_poll(outbound == nil ? -1 : input, output, diagnostic,
                                  Int32(min(20, max(1, remaining * 1000))), &ready)
            if polling != 0 { issue = .io(code: polling); break }
            // Read before writing: no request is released until hello has been validated.
            for (fd, flag) in [(output, Int32(2)), (diagnostic, 4)] where ready & flag != 0 {
                do {
                    guard try drain(fd, stdout: flag == 2, limit: 1, buffer: &buffer, lines: &lines) else { continue }
                    rr_close(fd)
                    if flag == 2 {
                        output = -1
                        if lines.hasPartial { invalidateOutput(.truncatedOutput) }
                    } else { diagnostic = -1 }
                } catch { issue = error }
            }
            if issue == nil, ready & 1 != 0, let data = outbound {
                var error: Int32 = 0
                let count = data.withUnsafeBytes { bytes in
                    rr_write(input, bytes.baseAddress!.advanced(by: written), min(65536, data.count - written), &error)
                }
                if count > 0 {
                    written += Int(count)
                    if written == data.count {
                        dispatched = true
                        outbound = nil
                        rr_close(input); input = -1
                    }
                } else if count == -2 || count == 0 { issue = .io(code: error) }
            }
        }
        // Stop first, then consume bytes already committed to the pipes. In particular,
        // cancellation must not overlook a mutation marker queued just before termination.
        rr_close(input)
        var finalStatus: Int32 = 0
        var waitedGrace: Int32 = 0
        let stopped = rr_stop(child.pid, &finalStatus, &waitedGrace)
        if stopped == 0 { status = finalStatus }
        else if issue == nil { issue = .io(code: stopped) }
        for fd in [output, diagnostic] where fd >= 0 {
            // Nonblocking, best-effort, and bounded even if a descendant escaped the group.
            _ = try? drain(fd, stdout: fd == output, limit: 512, buffer: &buffer, lines: &lines)
            rr_close(fd)
        }
        if lines.hasPartial { invalidateOutput(.truncatedOutput) }
        if issue == nil, result == nil || status != 0 { issue = .workerExited }
        let outcome: RuntimeReply.Outcome
        if let result { outcome = .result(result) }
        else if mutation || (dispatched && !parsing) { outcome = .outcomeUnknown(issue ?? .workerExited) }
        else { outcome = .failed(issue ?? .workerExited) }
        return RuntimeReply(outcome: outcome, diagnostics: diagnostics,
                            diagnosticsTruncated: diagnosticsTruncated, mutationStarted: mutation, issue: issue,
                            exitStatus: status, processID: child.pid, waitedForTerminationGrace: waitedGrace == 1)
    }

    // True only on EOF. A live poll reads at most one chunk per pipe.
    mutating func drain(
        _ fd: Int32, stdout: Bool, limit: Int, buffer: inout [UInt8], lines: inout Lines
    ) throws(RuntimeIssue) -> Bool {
        for _ in 0..<limit {
            var error: Int32 = 0
            let count = rr_read(fd, &buffer, buffer.count, &error)
            if count == -2 { throw .io(code: error) }
            guard count > 0 else { return count == 0 }
            if stdout {
                guard parsing else { continue }
                do { try lines.append(Data(buffer.prefix(count))) { try receive($0) } }
                catch { invalidateOutput((error as? RuntimeIssue) ?? .invalidFrame) }
            } else {
                let kept = min(count, RuntimeLimits.diagnosticBytes - diagnostics.count)
                diagnostics.append(contentsOf: buffer.prefix(kept))
                if kept < count { diagnosticsTruncated = true }
            }
        }
        return false
    }

    mutating func invalidateOutput(_ cause: RuntimeIssue) {
        // Corrupt stdout can hide a queued pre-save marker even if none was parsed.
        parsing = false
        result = nil
        if issue == nil { issue = cause }
    }

    mutating func receive(_ line: Data) throws {
        let frame = try Frame.decode(line)
        if !dispatched, outbound == nil {
            guard case .hello(let announced) = frame else { throw RuntimeIssue.unexpectedFrame }
            guard announced.utf8.elementsEqual(buildID.utf8) else { throw RuntimeIssue.buildMismatch }
            outbound = try Frame.request(request.base64EncodedString()).line()
            return
        }
        guard dispatched, result == nil else { throw RuntimeIssue.unexpectedFrame }
        switch frame {
        case .mutationStarted:
            guard !mutation else { throw RuntimeIssue.unexpectedFrame }
            mutation = true
        case .result(let payload): result = try Frame.bytes(payload)
        default: throw RuntimeIssue.unexpectedFrame
        }
    }
}
