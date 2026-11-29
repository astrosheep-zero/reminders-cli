import Foundation

extension OutputEnvelope {
    func text() throws -> String {
        var lines = error.map { ["\(status.rawValue): \($0.code.rawValue): \($0.message)"] } ?? []
        if let ids = error?.affectedIDs, !ids.isEmpty { lines.append("affectedIDs: " + ids.joined(separator: ", ")) }
        if let result, error == nil || result.kind == .batch { lines += try result.render() }
        lines += warnings.map { "warning: \($0)" }
        return (lines.isEmpty ? ["ok"] : lines).joined(separator: "\n") + "\n"
    }
}

private extension ResultDTO {
    func render() throws -> [String] {
        switch kind {
        case .help: return [help ?? ""]
        case .version: return [version ?? ""]
        case .image: return ["Image: \(fileName ?? "?") (\(contentType ?? "?")), \(byteCount ?? 0) bytes → \(savedPath ?? "JSON")"]
        case .reminders: return try rows(reminders?.flatMap(Self.reminder))
        case .mutation:
            guard let mutation else { return [] }
            return try ["Changed \(mutation.count) record(s)."] + mutation.affectedIDs + mutation.reminders.flatMap(Self.reminder) + mutation.lists.map(Self.list)
        case .deleted:
            return ["Deletion history: toolOnly (not system Recently Deleted)"] + rows(entries?.map {
                "\($0.id)  \($0.title)  [\($0.state.rawValue)]  list=\($0.listID)"
            })
        case .lists: return rows(lists?.map(Self.list))
        case .groups: return rows(groups?.map { "\($0.id)  \($0.name)" })
        case .sections: return rows(sections?.map { "\($0.id)  \($0.name)  list=\($0.listID)" })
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
                try ["[\(item.index)] \(item.status.rawValue)"] + (item.result?.render().map { "  " + $0 } ?? [])
            }
        }
    }
    func rows(_ values: [String]?) -> [String] { values.flatMap { $0.isEmpty ? nil : $0 } ?? ["No records."] }
    static func reminder(_ row: ReminderRow) throws -> [String] {
        let item = row.reminder, fields = item.fields
        let summary = ["\(item.id)  \(fields.completed ? "[x]" : "[ ]") \(fields.title)", fields.due.map { "due=\($0.iso8601)" },
            fields.start.map { "start=\($0.iso8601)" }, fields.priority == .none ? nil : "!\(fields.priority.rawValue)",
            fields.flagged ? "[flagged]" : nil, fields.urgent ? "[urgent]" : nil,
            fields.tags.isEmpty ? nil : fields.tags.map { "#" + $0 }.joined(separator: ","),
            "list=\(fields.listID)", "version=\(row.version)"].compactMap { $0 }.joined(separator: "  ")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func render(_ value: (any Encodable)?) throws -> String? {
            try value.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        }
        let details: [(String, String?)] = try [
            ("notes", fields.notes), ("url", fields.url), ("recurrence", render(fields.recurrence)),
            ("alerts", fields.alerts.isEmpty ? nil : fields.alerts.map { "\($0.before) \($0.unit.rawValue) before" }.joined(separator: ", ")),
            ("location", render(fields.location)), ("contact", render(fields.contact)),
            ("parentID", fields.parentID), ("sectionID", fields.sectionID), ("assigneeID", fields.assigneeID), ("position", render(fields.position)),
            ("images", item.images.isEmpty ? nil : render(item.images)), ("childIDs", item.childIDs.joined(separator: ", ")),
            ("creationDate", item.creationDate?.ISO8601Format()), ("lastModifiedDate", item.lastModifiedDate?.ISO8601Format()),
            ("completionDate", item.completionDate?.ISO8601Format())]
        return [summary] + details.compactMap { name, value in
            guard let value, !value.isEmpty else { return nil }
            return "  \(name): " + value.replacingOccurrences(of: "\n", with: "\n    ")
        }
    }
    static func list(_ row: ListRow) -> String {
        let list = row.list, fields = list.fields
        let members = list.members.map { "\($0.name)(\($0.id))" }.joined(separator: ",")
        return ["\(list.id)  \(fields.name)", list.isDefault ? "[default]" : nil, fields.pinned ? "[pinned]" : nil,
            fields.groupID.map { "group=\($0)" }, fields.color.map { "color=\($0)" }, fields.icon.map { "icon=\($0)" },
            members.isEmpty ? nil : "members=\(members)"].compactMap { $0 }.joined(separator: "  ")
    }
}
