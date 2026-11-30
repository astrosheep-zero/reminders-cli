import Foundation

extension OutputEnvelope {
    func text() throws -> String {
        var lines = error.map { ["\(status.rawValue): \($0.code.rawValue): \($0.message)"] } ?? []
        if let ids = error?.affectedIDs, !ids.isEmpty { lines.append("affectedIDs: " + ids.joined(separator: ", ")) }
        if let result, error == nil || result.kind == .batch { lines += try result.render(display) }
        lines += warnings.map { "warning: \($0)" }
        return (lines.isEmpty ? ["ok"] : lines).joined(separator: "\n") + "\n"
    }
}

private extension ResultDTO {
    func render(_ display: DisplayDirectory?) throws -> [String] {
        switch kind {
        case .help: return [help ?? ""]
        case .version: return [version ?? ""]
        case .image: return ["Image: \(fileName ?? "?") (\(contentType ?? "?")), \(byteCount ?? 0) bytes → \(savedPath ?? "JSON")"]
        case .reminders: return try Self.reminders(reminders ?? [], display)
        case .mutation:
            guard let mutation else { return [] }
            return try ["Changed \(mutation.count) record(s)."] + mutation.affectedIDs
                + Self.reminders(mutation.reminders, display) + mutation.lists.map { Self.list($0, display) }
        case .deleted:
            return ["Deletion history: toolOnly (not system Recently Deleted)"] + rows(entries?.map {
                "\($0.id)  \($0.title)  [\($0.state.rawValue)]  list=\(Self.label($0.listID, display?.lists))"
            })
        case .lists: return rows(lists?.map { Self.list($0, display) })
        case .groups: return rows(groups?.map { "\($0.id)  \($0.name)" })
        case .sections: return rows(sections?.map {
            "\($0.id)  \($0.name)  list=\(Self.label($0.listID, display?.lists))"
        })
        case .tags: return rows(tags?.map { "\($0.name)  open=\($0.openCount) total=\($0.totalCount)" })
        case .smartLists: return rows(smartLists?.map { "\($0.id)  \($0.name)" })
        case .templates: return rows(templates?.map { "\($0.id)  \($0.name)" })
        case .catalog:
            guard let c = catalog else { return [] }
            return ["lists: \(c.lists.count); groups: \(c.groups.count); sections: \(c.sections.count); tags: \(c.tags.count); smart lists: \(c.smartLists.count); templates: \(c.templates.count); use --json for records."]
        case .diagnostics:
            guard let d = diagnostics else { return [] }
            let checks = [("bundle", d.bundle), ("signature", d.signature), ("readProbe", d.readProbe), ("tccOwnership", d.tccOwnership)]
            return ["authorization: \(d.authorization)", "sandbox: \(d.sandbox)", "buildID: \(d.buildID)"] + checks.map { name, check in
                "\(name): \(check.status.rawValue) — \(check.message)" + (check.error.map { " (\($0.code.rawValue): \($0.message))" } ?? "")
            } + ["declared capabilities: \(d.capabilities.count) entries; use --json for details"]
        case .batch:
            return try ["Batch: \(completedCount ?? 0)/\(totalCount ?? 0) succeeded."] + (items ?? []).flatMap { item in
                try ["[\(item.index)] \(item.status.rawValue)"] + (item.result?.render(display).map { "  " + $0 } ?? [])
            }
        }
    }
    func rows(_ values: [String]?) -> [String] { values.flatMap { $0.isEmpty ? nil : $0 } ?? ["No records."] }

    static func label(_ id: String, _ table: [String: String]?) -> String {
        guard let name = table?[id.lowercased()] else { return id }
        return "\(name) (\(id))"
    }
    /// Subtasks indent only when their parent is in the same output.
    static func reminders(_ rows: [ReminderRow], _ display: DisplayDirectory?) throws -> [String] {
        let present = Set(rows.map { $0.reminder.id.lowercased() })
        return try rows.flatMap { row throws -> [String] in
            let nested = row.reminder.fields.parentID.map { present.contains($0.lowercased()) } ?? false
            return try reminder(row, display, indent: nested ? "  " : "")
        }
    }
    static func reminder(_ row: ReminderRow, _ display: DisplayDirectory?, indent: String = "") throws -> [String] {
        let item = row.reminder, fields = item.fields
        let summary = indent + (indent.isEmpty ? "" : "↳ ") + ["\(item.id)  \(fields.completed ? "[x]" : "[ ]") \(fields.title)",
            fields.due.map { "due=\($0.iso8601)" }, fields.start.map { "start=\($0.iso8601)" },
            fields.priority == .none ? nil : "!\(fields.priority.rawValue)",
            fields.flagged ? "[flagged]" : nil, fields.urgent ? "[urgent]" : nil,
            fields.tags.isEmpty ? nil : fields.tags.map { "#" + $0 }.joined(separator: ","),
            "list=\(label(fields.listID, display?.lists))", "version=\(row.version)"].compactMap { $0 }.joined(separator: "  ")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func render(_ value: (any Encodable)?) throws -> String? {
            try value.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        }
        let details: [(String, String?)] = [
            ("notes", fields.notes), ("url", fields.url), ("recurrence", try render(fields.recurrence)),
            ("alerts", fields.alerts.isEmpty ? nil : fields.alerts.map { "\($0.before) \($0.unit.rawValue) before" }.joined(separator: ", ")),
            ("location", try render(fields.location)), ("contact", try render(fields.contact)),
            ("parentID", fields.parentID.map { label($0, display?.reminders) }),
            ("sectionID", fields.sectionID.map { label($0, display?.sections) }),
            ("assigneeID", fields.assigneeID.map { label($0, display?.members) }),
            ("position", try render(fields.position)),
            ("images", item.images.isEmpty ? nil : try render(item.images)), ("childIDs", item.childIDs.joined(separator: ", ")),
            ("creationDate", item.creationDate?.ISO8601Format()), ("lastModifiedDate", item.lastModifiedDate?.ISO8601Format()),
            ("completionDate", item.completionDate?.ISO8601Format())]
        return [summary] + details.compactMap { name, value in
            guard let value, !value.isEmpty else { return nil }
            return indent + "  \(name): " + value.replacingOccurrences(of: "\n", with: "\n" + indent + "    ")
        }
    }
    static func list(_ row: ListRow, _ display: DisplayDirectory?) -> String {
        let list = row.list, fields = list.fields
        let members = list.members.map { "\($0.name)(\($0.id))" }.joined(separator: ",")
        let sort = fields.sort == .manual ? nil : "sort=\(fields.sort.rawValue)" + (fields.reverse ? ":reverse" : "")
        return ["\(list.id)  \(fields.name)", fields.kind == .groceries ? "[groceries]" : nil,
            list.isDefault ? "[default]" : nil, fields.pinned ? "[pinned]" : nil,
            fields.groupID.map { "group=\(label($0, display?.groups))" }, fields.color.map { "color=\($0)" },
            fields.icon.map { "icon=\($0)" }, sort,
            members.isEmpty ? nil : "members=\(members)"].compactMap { $0 }.joined(separator: "  ")
    }
}
