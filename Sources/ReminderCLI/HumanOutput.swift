import ReminderCore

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
        case .reminders: return try rows(reminders?.map(Self.reminder))
        case .mutation:
            guard let mutation else { return [] }
            return try ["Changed \(mutation.count) record(s)."] + mutation.affectedIDs + mutation.reminders.map(Self.reminder) + mutation.lists.map(Self.list)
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
    static func reminder(_ item: Reminder) throws -> String {
        let f = item.fields
        let due = f.due.map { "  due=\($0.iso8601)" } ?? "", start = f.start.map { "  start=\($0.iso8601)" } ?? ""
        return "\(item.id)  \(f.completed ? "[x]" : "[ ]") \(f.title)\(due)\(start)  list=\(f.listID)  version=\(try item.version())"
    }
    static func list(_ list: ReminderList) -> String {
        let members = list.members.map { "\($0.name)(\($0.id))" }.joined(separator: ",")
        return "\(list.id)  \(list.fields.name)" + (list.isDefault ? "  [default]" : "") + (members.isEmpty ? "" : "  members=" + members)
    }
}
