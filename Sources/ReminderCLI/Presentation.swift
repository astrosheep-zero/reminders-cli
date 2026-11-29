import Foundation
import ReminderCore
import ReminderRuntime

struct OutputEnvelope: Codable {
    var status: ExecutionResult.Status = .ok
    var result: ResultDTO? = nil
    var error: Failure? = nil
    var warnings: [String] = []
    var exitStatus: Int32 { Int32(error?.code.exitStatus ?? (status == .ok ? 0 : 6)) }
    static let caution = "The operation may have taken effect. Do not blindly retry writes; inspect state first."

    static func failure(_ error: Failure) -> Self {
        let unknown = error.code == .outcomeUnknown
        return Self(status: unknown ? .unknown : .failed, error: error, warnings: unknown ? [caution] : [])
    }
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        encoder.userInfo[Reminder.includeVersion] = true
        return try encoder.encode(self)
    }
}

struct ResultDTO: Codable, Sendable {
    enum Kind: String, Codable {
        case reminders, mutation, deleted, image, batch, diagnostics, help, version
        case catalog, lists, groups, sections, tags, smartLists, templates
    }
    var kind: Kind
    var reminders: [Reminder]? = nil
    var mutation: MutationResult? = nil
    var scope: DeletedResult.Scope? = nil
    var entries: [DeletionEntry]? = nil
    var fileName: String? = nil
    var contentType: String? = nil
    var byteCount: Int? = nil
    var bytes: Data? = nil
    var savedPath: String? = nil
    var completedCount: Int? = nil
    var totalCount: Int? = nil
    var items: [BatchItem<ResultDTO>]? = nil
    var diagnostics: Diagnostics? = nil
    var command: String? = nil
    var help: String? = nil
    var version: String? = nil
    var buildID: String? = nil
    var catalog: Catalog? = nil
    var lists: [ReminderList]? = nil
    var groups: [NamedEntity]? = nil
    var sections: [Section]? = nil
    var tags: [Tag]? = nil
    var smartLists: [SmartList]? = nil
    var templates: [NamedEntity]? = nil

    init(kind: Kind) { self.kind = kind }
    init(_ value: OperationResult) {
        switch value {
        case .reminders(let records):
            kind = .reminders
            reminders = records
        case .mutation(let receipt):
            kind = .mutation
            mutation = receipt
        case .deleted(let history):
            kind = .deleted
            scope = history.scope
            entries = history.entries
        case .image(let value):
            kind = .image
            fileName = value.fileName
            contentType = value.contentType
            byteCount = value.bytes.count
            bytes = value.bytes
        case .catalog(let data, let scope):
            kind = Kind(rawValue: scope.rawValue)!
            switch scope {
            case .all: catalog = data
            case .lists: lists = data.lists
            case .groups: groups = data.groups
            case .sections: sections = data.sections
            case .tags: tags = data.tags
            case .smartLists: smartLists = data.smartLists
            case .templates: templates = data.templates
            }
        }
    }
}

enum Presentation {
    static func output(_ response: WorkerResponse) -> OutputEnvelope {
        switch response {
        case .diagnostics(var diagnostics):
            var output = diagnostics.error.map(OutputEnvelope.failure) ?? OutputEnvelope()
            diagnostics.error = nil
            var result = ResultDTO(kind: .diagnostics)
            result.diagnostics = diagnostics
            output.result = result
            output.warnings += diagnostics.notes
            return output
        case .operations(let items, let total, let batch):
            let stopped = items.last.flatMap { $0.status == .ok ? nil : $0 }
            let committed = items.filter { $0.status == .ok && $0.mutated }
            var warnings = items.flatMap(warnings(for:))
            var failure = stopped?.error
            if let failed = failure, !committed.isEmpty {
                failure?.affectedIDs = unique(committed.flatMap { receipt($0.result).affectedIDs } + failed.affectedIDs)
                warnings.append("\(committed.count) item(s) committed before stopping.")
            }
            var result: ResultDTO?
            if batch {
                var body = ResultDTO(kind: .batch)
                body.completedCount = items.count - (stopped == nil ? 0 : 1)
                body.totalCount = total
                body.items = items.map { item in
                    var display = item.map(ResultDTO.init)
                    display.warnings = Self.warnings(for: item)
                    return display
                }
                result = body
            } else if let stopped { result = stopped.result.map(ResultDTO.init) }
            else { result = merge(items.compactMap(\.result)).map(ResultDTO.init) }
            return OutputEnvelope(status: stopped?.status ?? .ok, result: result, error: failure, warnings: warnings)
        }
    }

    private static func warnings(for item: BatchItemResult) -> [String] {
        item.status == .unknown && item.warnings.isEmpty ? [OutputEnvelope.caution] : item.warnings
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0.lowercased()).inserted }
    }
    private static func receipt(_ result: OperationResult?) -> MutationResult {
        if case .mutation(let result) = result { return result }
        return MutationResult(affectedIDs: [])
    }
    private static func merge(_ results: [OperationResult]) -> OperationResult? {
        guard results.count > 1 else { return results.first }
        if case .reminders = results.first {
            return .reminders(results.flatMap { if case .reminders(let records) = $0 { return records } else { return [] } })
        }
        let receipts = results.map { receipt($0) }
        return .mutation(MutationResult(affectedIDs: unique(receipts.flatMap(\.affectedIDs)),
                                        reminders: receipts.flatMap(\.reminders), lists: receipts.flatMap(\.lists)))
    }

    static func transport(_ outcome: RuntimeReply.Outcome, request: WorkerRequest, sawMutation: Bool) -> OutputEnvelope {
        switch outcome {
        case .result(let data):
            do {
                let response = try JSONDecoder().decode(WorkerResponse.self, from: data)
                try response.validate(request: request, sawMutation: sawMutation)
                return output(response)
            } catch {
                let unknown = sawMutation || (error as? Failure)?.code == .outcomeUnknown
                return .failure(Failure(unknown ? .outcomeUnknown : .backend, "Invalid worker response: \(error)"))
            }
        case .outcomeUnknown(let issue): return .failure(Failure(.outcomeUnknown, "Worker lost the final answer: \(issue)"))
        case .failed(let issue):
            let code: ErrorCode = switch issue {
            case .spawnRefused(_, let disclaim): disclaim ? .sandbox : .io
            case .oversizedPayload, .invalidConfiguration: .invalidInput
            default: .io
            }
            return .failure(Failure(code, "Worker transport failed before mutation: \(issue)"))
        }
    }
}
