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

extension OutputEnvelope {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(status: try c.decode(ExecutionResult.Status.self, forKey: .status),
            result: try c.decodeIfPresent(ResultDTO.self, forKey: .result),
            error: try c.decodeIfPresent(Failure.self, forKey: .error),
            warnings: try c.decodeIfPresent([String].self, forKey: .warnings) ?? [])
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(result, forKey: .result)
        try c.encodeIfPresent(error, forKey: .error)
        if !warnings.isEmpty { try c.encode(warnings, forKey: .warnings) }
    }
}

// Flat projection of editable fields and record metadata; defaults are omitted on the wire.
struct ReminderRow: Codable, Sendable, Equatable {
    let reminder: Reminder
    private enum Key: String, CodingKey {
        case id, title, listID, notes, due, start, recurrence, alerts, location, contact, url, priority, flagged,
             urgent, completed, tags, parentID, sectionID, position, assigneeID, images, childIDs,
             creationDate, lastModifiedDate, completionDate
    }

    init(_ reminder: Reminder) { self.reminder = reminder }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let fields = ReminderFields(title: try c.decode(String.self, forKey: .title),
            listID: try c.decode(String.self, forKey: .listID),
            notes: try c.decodeIfPresent(String.self, forKey: .notes),
            due: try c.decodeIfPresent(ReminderDate.self, forKey: .due),
            start: try c.decodeIfPresent(ReminderDate.self, forKey: .start),
            recurrence: try c.decodeIfPresent(Recurrence.self, forKey: .recurrence),
            alerts: try c.decodeIfPresent([EarlyAlert].self, forKey: .alerts) ?? [],
            location: try c.decodeIfPresent(LocationAlert.self, forKey: .location),
            contact: try c.decodeIfPresent(ContactAlert.self, forKey: .contact),
            url: try c.decodeIfPresent(String.self, forKey: .url),
            priority: try c.decodeIfPresent(Priority.self, forKey: .priority) ?? .none,
            flagged: try c.decodeIfPresent(Bool.self, forKey: .flagged) ?? false,
            urgent: try c.decodeIfPresent(Bool.self, forKey: .urgent) ?? false,
            completed: try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false,
            tags: try c.decodeIfPresent([String].self, forKey: .tags) ?? [],
            parentID: try c.decodeIfPresent(String.self, forKey: .parentID),
            sectionID: try c.decodeIfPresent(String.self, forKey: .sectionID),
            position: try c.decodeIfPresent(Position.self, forKey: .position),
            assigneeID: try c.decodeIfPresent(String.self, forKey: .assigneeID))
        reminder = Reminder(id: try c.decode(String.self, forKey: .id), fields: fields,
            images: try c.decodeIfPresent([ImageAttachment].self, forKey: .images) ?? [],
            childIDs: try c.decodeIfPresent([String].self, forKey: .childIDs) ?? [],
            creationDate: try c.decodeIfPresent(Date.self, forKey: .creationDate),
            lastModifiedDate: try c.decodeIfPresent(Date.self, forKey: .lastModifiedDate),
            completionDate: try c.decodeIfPresent(Date.self, forKey: .completionDate))
    }
    func encode(to encoder: Encoder) throws {
        let f = reminder.fields
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(reminder.id, forKey: .id)
        try c.encode(f.title, forKey: .title)
        try c.encode(f.listID, forKey: .listID)
        try c.encodeIfPresent(f.notes, forKey: .notes)
        try c.encodeIfPresent(f.due, forKey: .due)
        try c.encodeIfPresent(f.start, forKey: .start)
        try c.encodeIfPresent(f.recurrence, forKey: .recurrence)
        if !f.alerts.isEmpty { try c.encode(f.alerts, forKey: .alerts) }
        try c.encodeIfPresent(f.location, forKey: .location)
        try c.encodeIfPresent(f.contact, forKey: .contact)
        try c.encodeIfPresent(f.url, forKey: .url)
        if f.priority != .none { try c.encode(f.priority, forKey: .priority) }
        if f.flagged { try c.encode(true, forKey: .flagged) }
        if f.urgent { try c.encode(true, forKey: .urgent) }
        if f.completed { try c.encode(true, forKey: .completed) }
        if !f.tags.isEmpty { try c.encode(f.tags, forKey: .tags) }
        try c.encodeIfPresent(f.parentID, forKey: .parentID)
        try c.encodeIfPresent(f.sectionID, forKey: .sectionID)
        try c.encodeIfPresent(f.position, forKey: .position)
        try c.encodeIfPresent(f.assigneeID, forKey: .assigneeID)
        if !reminder.images.isEmpty { try c.encode(reminder.images, forKey: .images) }
        if !reminder.childIDs.isEmpty { try c.encode(reminder.childIDs, forKey: .childIDs) }
        try c.encodeIfPresent(reminder.creationDate, forKey: .creationDate)
        try c.encodeIfPresent(reminder.lastModifiedDate, forKey: .lastModifiedDate)
        try c.encodeIfPresent(reminder.completionDate, forKey: .completionDate)
    }
}

struct ListRow: Codable, Sendable, Equatable {
    let list: ReminderList
    private enum Key: String, CodingKey {
        case id, name, color, icon, groupID, pinned, kind, sort, reverse, position, isDefault, members
    }

    init(_ list: ReminderList) { self.list = list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let fields = ListFields(name: try c.decode(String.self, forKey: .name),
            color: try c.decodeIfPresent(String.self, forKey: .color),
            icon: try c.decodeIfPresent(String.self, forKey: .icon),
            groupID: try c.decodeIfPresent(String.self, forKey: .groupID),
            pinned: try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,
            kind: try c.decodeIfPresent(ListKind.self, forKey: .kind) ?? .standard,
            sort: try c.decodeIfPresent(ListSort.self, forKey: .sort) ?? .manual,
            reverse: try c.decodeIfPresent(Bool.self, forKey: .reverse) ?? false,
            position: try c.decodeIfPresent(Position.self, forKey: .position))
        list = ReminderList(id: try c.decode(String.self, forKey: .id), fields: fields,
            isDefault: try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false,
            members: try c.decodeIfPresent([Member].self, forKey: .members) ?? [])
    }
    func encode(to encoder: Encoder) throws {
        let f = list.fields
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(list.id, forKey: .id)
        try c.encode(f.name, forKey: .name)
        try c.encodeIfPresent(f.color, forKey: .color)
        try c.encodeIfPresent(f.icon, forKey: .icon)
        try c.encodeIfPresent(f.groupID, forKey: .groupID)
        if f.pinned { try c.encode(true, forKey: .pinned) }
        if f.kind != .standard { try c.encode(f.kind, forKey: .kind) }
        if f.sort != .manual { try c.encode(f.sort, forKey: .sort) }
        if f.reverse { try c.encode(true, forKey: .reverse) }
        try c.encodeIfPresent(f.position, forKey: .position)
        if list.isDefault { try c.encode(true, forKey: .isDefault) }
        if !list.members.isEmpty { try c.encode(list.members, forKey: .members) }
    }
}

struct MutationRow: Codable, Sendable, Equatable {
    let affectedIDs: [String]
    let reminders: [ReminderRow]
    let lists: [ListRow]
    let count: Int
}

extension MutationRow {
    private enum Key: String, CodingKey { case affectedIDs, reminders, lists, count }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let affectedIDs = try c.decode([String].self, forKey: .affectedIDs)
        self.init(affectedIDs: affectedIDs,
            reminders: try c.decodeIfPresent([ReminderRow].self, forKey: .reminders) ?? [],
            lists: try c.decodeIfPresent([ListRow].self, forKey: .lists) ?? [],
            count: try c.decodeIfPresent(Int.self, forKey: .count) ?? affectedIDs.count)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(affectedIDs, forKey: .affectedIDs)
        if !reminders.isEmpty { try c.encode(reminders, forKey: .reminders) }
        if !lists.isEmpty { try c.encode(lists, forKey: .lists) }
        try c.encode(count, forKey: .count)
    }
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
        case reminders, mutation, deleted, image, diagnostics, help, version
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
            self.init(kind: .reminders, reminders: records.map(ReminderRow.init))
        case .mutation(let receipt):
            self.init(kind: .mutation, mutation: MutationRow(affectedIDs: receipt.affectedIDs,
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
        case .operations(let items, _, let display):
            let stopped = items.last.flatMap { $0.status == .ok ? nil : $0 }
            let committed = items.filter { $0.status == .ok && $0.mutated }
            var warnings = items.flatMap(warnings(for:))
            var failure = stopped?.error
            if let failed = failure, !committed.isEmpty {
                failure?.affectedIDs = unique(committed.flatMap { receipt($0.result).affectedIDs } + failed.affectedIDs)
                warnings.append("\(committed.count) item(s) committed before stopping.")
            }
            let result: ResultDTO?
            if let stopped { result = try stopped.result.map(ResultDTO.init) }
            else { result = try merge(items.compactMap(\.result)).map(ResultDTO.init) }
            return OutputEnvelope(status: stopped?.status ?? .ok, result: result, error: failure, warnings: warnings, display: display)
        }
    }

    private static func warnings(for item: OperationItemResult) -> [String] {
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
