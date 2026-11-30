import Foundation
import ReminderCore

func workerPayload(_ payload: some Encodable) throws -> Data {
    let encoder = JSONEncoder()
    // Base64 may consist almost entirely of slashes. Escaping them would double the wire size.
    encoder.outputFormatting = .withoutEscapingSlashes
    return try encoder.encode(payload)
}

enum WorkerRequest: Codable, Sendable, Equatable {
    case operations([Command], batchMode: Bool, display: Bool), setup, doctor
}

/// Friendly names resolved in the worker for plain text only; never part of the `--json` contract.
struct DisplayDirectory: Codable, Sendable, Equatable {
    var lists: [String: String] = [:]
    var groups: [String: String] = [:]
    var sections: [String: String] = [:]
    var members: [String: String] = [:]
    var reminders: [String: String] = [:]
}

typealias BatchItemResult = BatchItem<OperationResult>

struct BatchItem<Payload: Codable & Sendable>: Codable, Sendable {
    let index: Int
    var status: ExecutionResult.Status
    var result: Payload?
    var error: Failure?
    var warnings: [String]
    let mutated: Bool
}

extension BatchItemResult {
    init(index: Int, execution: ExecutionResult, mutated: Bool) {
        self.init(index: index, status: execution.status, result: execution.result, error: execution.error,
                  warnings: execution.warnings, mutated: mutated)
        if mutated, status == .failed, let failure = error {
            status = .unknown
            error = Failure(.outcomeUnknown, failure.message, underlyingCode: failure.code, affectedIDs: failure.affectedIDs)
        }
    }
}

struct DiagnosticCheck: Codable, Sendable {
    enum Status: String, Codable, Sendable { case passed, failed, skipped, unverified }
    var status: Status
    var message: String
    var error: Failure? = nil
}

struct Diagnostics: Codable, Sendable {
    var authorization: String
    var sandbox: String
    var buildID: String
    var capabilities: [String]
    var notes: [String]
    var bundle = DiagnosticCheck(status: .unverified, message: "Bundle not inspected")
    var signature = DiagnosticCheck(status: .unverified, message: "Signature not inspected")
    var readProbe = DiagnosticCheck(status: .skipped, message: "Read probe not requested")
    var tccOwnership = DiagnosticCheck(status: .unverified, message: "Static authorization and a read probe do not independently verify macOS TCC ownership attribution")
    var error: Failure? = nil
}

enum WorkerResponse: Codable, Sendable {
    case operations(items: [BatchItemResult], totalCount: Int, batchMode: Bool, display: DisplayDirectory?)
    case diagnostics(Diagnostics)

    func validate(request: WorkerRequest, sawMutation: Bool) throws {
        let contradiction = Failure(.outcomeUnknown, "Worker response contradicts the mutation marker or request")
        switch (request, self) {
        case (.setup, .diagnostics): return
        case (.doctor, .diagnostics(let report)) where !sawMutation && report.error == nil: return
        case (.operations(let commands, let batch, _), .operations(let items, let count, let mode, _)):
            guard sawMutation == items.contains(where: \.mutated),
                  !items.contains(where: { $0.mutated && $0.status == .failed }) else { throw contradiction }
            guard count == commands.count, batch == mode, items.count <= count,
                  items.count == count || items.last.map({ $0.status != .ok }) == true else {
                throw Failure(.backend, "Incomplete or mismatched worker result")
            }
            for (index, item) in items.enumerated() {
                guard index == item.index, item.status == .ok || index == items.count - 1,
                      item.matches(commands[index]) else { throw Failure(.backend, "Invalid worker result at item \(index)") }
            }
        default: throw contradiction
        }
    }
}

private extension BatchItemResult {
    func matches(_ command: Command) -> Bool {
        switch status {
        case .failed: return error != nil && error?.code != .outcomeUnknown && result == nil
        case .unknown:
            guard error?.code == .outcomeUnknown else { return false }
            if case .mutation = result { return mutated }
            return result == nil
        case .ok: guard error == nil else { return false }
        }
        switch (command, result) {
        case (.catalog(let requested, _), .catalog(_, let returned)): return !mutated && requested == returned
        case (.find, .reminders), (.show, .reminders), (.deleted, .deleted), (.image, .image): return !mutated
        case (.list(.clearCompleted), .mutation(let receipt)) where receipt.count == 0: return true
        case (.create, .mutation), (.update, .mutation), (.complete, .mutation), (.delete, .mutation),
             (.restore, .mutation), (.list, .mutation), (.group, .mutation), (.section, .mutation),
             (.tag, .mutation), (.smartList, .mutation), (.template, .mutation): return mutated
        default: return false
        }
    }
}
