import Foundation
import ReminderCore
import ReminderRuntime

extension ErrorCode {
    var exitStatus: Int32 {
        switch self {
        case .invalidInput: 1
        case .notFound, .ambiguous, .conflict: 2
        case .permission, .sandbox: 3
        case .unsupported: 4
        case .outcomeUnknown: 5
        case .backend, .io, .internal: 6
        }
    }
}

struct OutputEnvelope: Codable {
    var status: ExecutionResult.Status = .ok
    var result: ResultDTO? = nil
    var error: Failure? = nil
    var warnings: [String] = []
    /// Plain-text names only; excluded from the JSON contract.
    var display: DisplayDirectory? = nil
    private enum CodingKeys: String, CodingKey { case status, result, error, warnings }
    var exitStatus: Int32 { error?.code.exitStatus ?? (status == .ok ? 0 : 6) }
    static let caution = "The operation may have taken effect. Do not blindly retry writes; inspect state first."

    static func failure(_ error: Failure) -> Self {
        let unknown = error.code == .outcomeUnknown
        return Self(status: unknown ? .unknown : .failed, error: error, warnings: unknown ? [caution] : [])
    }
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
}

// Encode editable fields and record metadata into the same JSON object.
struct ReminderRow: Codable, Sendable, Equatable {
    let reminder: Reminder
    let version: String
    private enum Key: String, CodingKey { case id, images, childIDs, creationDate, lastModifiedDate, completionDate, version }

    init(_ reminder: Reminder) throws {
        self.reminder = reminder
        version = try reminder.version()
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        reminder = try Reminder(id: c.decode(String.self, forKey: .id), fields: ReminderFields(from: decoder),
            images: c.decode([ImageAttachment].self, forKey: .images), childIDs: c.decode([String].self, forKey: .childIDs),
            creationDate: c.decodeIfPresent(Date.self, forKey: .creationDate), lastModifiedDate: c.decodeIfPresent(Date.self, forKey: .lastModifiedDate),
            completionDate: c.decodeIfPresent(Date.self, forKey: .completionDate))
        version = try c.decode(String.self, forKey: .version)
    }
    func encode(to encoder: Encoder) throws {
        try reminder.fields.encode(to: encoder)
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(reminder.id, forKey: .id)
        try c.encode(reminder.images, forKey: .images)
        try c.encode(reminder.childIDs, forKey: .childIDs)
        try c.encodeIfPresent(reminder.creationDate, forKey: .creationDate)
        try c.encodeIfPresent(reminder.lastModifiedDate, forKey: .lastModifiedDate)
        try c.encodeIfPresent(reminder.completionDate, forKey: .completionDate)
        try c.encode(version, forKey: .version)
    }
}

struct ListRow: Codable, Sendable, Equatable {
    let list: ReminderList
    private enum Key: String, CodingKey { case id, isDefault, members }

    init(_ list: ReminderList) { self.list = list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        list = try ReminderList(id: c.decode(String.self, forKey: .id), fields: ListFields(from: decoder),
            isDefault: c.decode(Bool.self, forKey: .isDefault), members: c.decode([Member].self, forKey: .members))
    }
    func encode(to encoder: Encoder) throws {
        try list.fields.encode(to: encoder)
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(list.id, forKey: .id)
        try c.encode(list.isDefault, forKey: .isDefault)
        try c.encode(list.members, forKey: .members)
    }
}

struct MutationRow: Codable, Sendable, Equatable {
    let affectedIDs: [String]
    let reminders: [ReminderRow]
    let lists: [ListRow]
    let count: Int
}

struct CatalogRow: Codable, Sendable, Equatable {
    let lists: [ListRow]
    let groups: [NamedEntity]
    let sections: [Section]
    let tags: [Tag]
    let smartLists: [SmartList]
    let templates: [NamedEntity]
}

struct ResultDTO: Codable, Sendable {
    enum Kind: String, Codable {
        case reminders, mutation, deleted, image, batch, diagnostics, help, version
        case catalog, lists, groups, sections, tags, smartLists, templates
    }
    var kind: Kind
    var reminders: [ReminderRow]? = nil
    var mutation: MutationRow? = nil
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
    var catalog: CatalogRow? = nil
    var lists: [ListRow]? = nil
    var groups: [NamedEntity]? = nil
    var sections: [Section]? = nil
    var tags: [Tag]? = nil
    var smartLists: [SmartList]? = nil
    var templates: [NamedEntity]? = nil
}

extension ResultDTO {
    init(_ value: OperationResult) throws {
        switch value {
        case .reminders(let records):
            self.init(kind: .reminders, reminders: try records.map(ReminderRow.init))
        case .mutation(let receipt):
            self.init(kind: .mutation, mutation: try MutationRow(affectedIDs: receipt.affectedIDs,
                reminders: receipt.reminders.map(ReminderRow.init), lists: receipt.lists.map(ListRow.init), count: receipt.count))
        case .deleted(let history):
            self.init(kind: .deleted, scope: history.scope, entries: history.entries)
        case .image(let value):
            self.init(kind: .image, fileName: value.fileName, contentType: value.contentType, byteCount: value.bytes.count, bytes: value.bytes)
        case .catalog(let data, let scope):
            switch scope {
            case .all: self.init(kind: .catalog, catalog: CatalogRow(lists: data.lists.map(ListRow.init),
                groups: data.groups, sections: data.sections, tags: data.tags, smartLists: data.smartLists, templates: data.templates))
            case .lists: self.init(kind: .lists, lists: data.lists.map(ListRow.init))
            case .groups: self.init(kind: .groups, groups: data.groups)
            case .sections: self.init(kind: .sections, sections: data.sections)
            case .tags: self.init(kind: .tags, tags: data.tags)
            case .smartLists: self.init(kind: .smartLists, smartLists: data.smartLists)
            case .templates: self.init(kind: .templates, templates: data.templates)
            }
        }
    }
}

enum Presentation {
    static func output(_ response: WorkerResponse) throws -> OutputEnvelope {
        switch response {
        case .diagnostics(var diagnostics):
            var output = diagnostics.error.map(OutputEnvelope.failure) ?? OutputEnvelope()
            diagnostics.error = nil
            output.result = ResultDTO(kind: .diagnostics, diagnostics: diagnostics)
            output.warnings += diagnostics.notes
            return output
        case .operations(let items, let total, let batch, let display):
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
                let displayed = try items.map { item in
                    try BatchItem(index: item.index, status: item.status, result: item.result.map(ResultDTO.init),
                        error: item.error, warnings: Self.warnings(for: item), mutated: item.mutated)
                }
                result = ResultDTO(kind: .batch, completedCount: items.count - (stopped == nil ? 0 : 1), totalCount: total, items: displayed)
            } else if let stopped { result = try stopped.result.map(ResultDTO.init) }
            else { result = try merge(items.compactMap(\.result)).map(ResultDTO.init) }
            return OutputEnvelope(status: stopped?.status ?? .ok, result: result, error: failure, warnings: warnings, display: display)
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
            var seen = Set<String>()
            let records = results.flatMap { result -> [Reminder] in
                if case .reminders(let records) = result { return records }
                return []
            }.filter { seen.insert($0.id.lowercased()).inserted }
            return .reminders(records)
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
                return try output(response)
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
