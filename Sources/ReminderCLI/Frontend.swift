import Foundation
import Dispatch
import Darwin
import ReminderCore
import ReminderRuntime

func writeError(_ text: String) { try? FileHandle.standardError.write(contentsOf: Data(text.utf8)) }

/// Dispatch handlers run on a queue, not inside a raw signal handler. Runtime owns kill/reap.
final class FrontendInterrupts {
    let cancellation = RuntimeCancellation()
    private var sources: [DispatchSourceSignal] = []
    private var originals: [(Int32, sig_t?)] = []
    init(onInterrupt: @escaping @Sendable () -> Void = {}) {
        let token = cancellation
        for number in [SIGINT, SIGTERM] {
            originals.append((number, signal(number, SIG_IGN)))
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler { token.cancel(); onInterrupt() }
            source.resume(); sources.append(source)
        }
    }
    deinit {
        sources.forEach { $0.cancel() }
        originals.forEach { signal($0.0, $0.1) }
    }
}

/// Local answers need no worker and never spawn one.
func localEnvelope(_ request: Invocation.Request) throws -> OutputEnvelope? {
    var result: ResultDTO
    switch request {
    case .help(let topic):
        result = ResultDTO(kind: .help)
        result.command = topic
        result.help = try CLIHelp.text(topic)
    case .version:
        result = ResultDTO(kind: .version)
        result.version = BuildIdentity.version
        result.buildID = BuildIdentity.current
    case .worker: return nil
    }
    return OutputEnvelope(result: result)
}

func saveImage(_ output: inout OutputEnvelope, to path: String) throws {
    guard output.status == .ok, output.result?.kind == .image, let bytes = output.result?.bytes else { return }
    try bytes.write(to: URL(fileURLWithPath: path), options: .atomic)
    output.result?.savedPath = path
    output.result?.bytes = nil
}

/// The client/buildID parameters are deterministic test seams; the shipped entry uses the same executable.
func frontend(_ arguments: [String], client: RuntimeClient = RuntimeClient(), buildID: String = BuildIdentity.current) -> Int32 {
    let wantsJSON = Invocation.prefix(arguments).contains("--json")
    var output: OutputEnvelope
    do {
        let invocation = try CLIParser.parse(arguments)
        if let local = try localEnvelope(invocation.request) {
            output = local
        } else {
            guard case .worker(let request) = invocation.request else { throw invalid("Expected a worker command") }
            let interrupts = FrontendInterrupts()
            let deadline = if case .setup = request { RuntimeLimits.setupDeadline } else { RuntimeLimits.defaultDeadline }
            let data = try workerPayload(request)
            let reply = withExtendedLifetime(interrupts) {
                client.execute(request: data, buildID: buildID, deadline: deadline, cancellation: interrupts.cancellation)
            }
            if !reply.diagnostics.isEmpty { try? FileHandle.standardError.write(contentsOf: reply.diagnostics) }
            output = Presentation.transport(reply.outcome, request: request, sawMutation: reply.mutationStarted)
            if let issue = reply.issue { output.warnings.append("Worker transport reported: \(issue)") }
            if reply.diagnosticsTruncated { output.warnings.append("Worker stderr diagnostics were truncated at 64 KiB.") }
            if let path = invocation.imageOut { try saveImage(&output, to: path) }
        }
    } catch {
        output = .failure(error as? Failure ?? Failure(.io, String(describing: error)))
    }
    do {
        if wantsJSON { try FileHandle.standardOutput.write(contentsOf: output.json() + Data([10])) }
        else {
            let handle = output.status == .ok ? FileHandle.standardOutput : FileHandle.standardError
            try handle.write(contentsOf: Data(output.text().utf8))
        }
        return output.exitStatus
    } catch {
        writeError("Output unavailable: \(error). A submitted operation may have taken effect; do not blindly retry.\n")
        return 5
    }
}
