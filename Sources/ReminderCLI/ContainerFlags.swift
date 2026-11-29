import Foundation
import ReminderCore

extension Arguments {
    mutating func container(_ name: String) throws -> Command {
        switch name {
        case "lists", "sections", "groups", "tags", "smart-lists", "templates":
            let scope = name == "smart-lists" ? CatalogScope.smartLists : CatalogScope(rawValue: name)!
            let list = scope == .sections ? take("list") : nil
            try finish(0...0)
            return .catalog(scope, list: list)
        case "lists add", "lists edit":
            let target = try target()
            var patch = ListPatch()
            patch.color = take("color")
            patch.icon = take("icon")
            patch.groupID = take("group")
            patch.pinned = bool("pinned")
            patch.kind = try typed("kind", ListKind.init(rawValue:))
            patch.sort = try typed("sort", ListSort.init(rawValue:))
            patch.position = try position()
            if name == "lists add" {
                return .list(.create(ListFields(name: target, color: patch.color, icon: patch.icon, groupID: patch.groupID,
                    pinned: patch.pinned ?? false, kind: patch.kind ?? .standard, sort: patch.sort ?? .manual, position: patch.position)))
            }
            patch.name = take("name")
            let clear = try clearFields { ListClear(rawValue: $0 == "group" ? "groupID" : $0) }
            try patch.validate(clear: clear)
            return .list(.update(target, patch, clear: clear))
        case "sections add", "sections edit":
            let target = try target(), list = try require("list"), position = try position()
            if name == "sections add" { return .section(.create(list: list, name: target, position: position)) }
            let patch = SectionPatch(name: take("name"), position: position)
            try patch.validate()
            return .section(.update(list: list, section: target, patch: patch))
        case "groups add": return .group(.create(try target()))
        case "groups rename": return try .group(.rename(target(count: 2), name: positionals[1]))
        case "tags rename": return try .tag(.rename(target(count: 2), name: positionals[1]))
        case "smart-lists add", "smart-lists edit":
            let target = try target()
            var patch = SmartListPatch()
            patch.color = take("color")
            patch.icon = take("icon")
            patch.match = try typed("match", MatchMode.init(rawValue:))
            if let text = take("filters") {
                do { patch.filters = try JSONDecoder().decode([SmartFilter].self, from: Data(text.utf8)) }
                catch { throw invalid("Invalid --filters: \(error)") }
            }
            if name == "smart-lists add" {
                guard let filters = patch.filters else { throw invalid("--filters is required") }
                try Validation.filters(filters)
                return .smartList(.create(SmartListDraft(name: target, color: patch.color, icon: patch.icon, match: patch.match ?? .all, filters: filters)))
            }
            patch.name = take("name")
            let clear = try clearFields(SmartListClear.init(rawValue:))
            try patch.validate(clear: clear)
            return .smartList(.update(target, patch, clear: clear))
        case "templates add": return try .template(.create(name: target(), list: require("from-list"), includeCompleted: bool("include-completed") ?? false))
        case "templates use": return try .template(.use(target(), newListName: take("name")))
        case "lists delete", "lists clear-completed", "sections delete", "groups delete", "tags delete", "smart-lists delete", "templates delete":
            guard bool("yes") == true else { throw invalid("\(name) requires -y or --yes") }
            let target = try target()
            switch name {
            case "lists delete": return .list(.delete(target, confirmed: true))
            case "lists clear-completed": return .list(.clearCompleted(target, confirmed: true))
            case "sections delete": return try .section(.delete(list: require("list"), section: target, confirmed: true))
            case "groups delete": return .group(.delete(target, confirmed: true))
            case "tags delete": return .tag(.delete(target, confirmed: true))
            case "smart-lists delete": return .smartList(.delete(target, confirmed: true))
            default: return .template(.delete(target, confirmed: true))
            }
        default: throw invalid("Unknown command: \(name)")
        }
    }

    private mutating func clearFields<T>(_ parse: (String) -> T?) throws -> [T] {
        try list("clear").map { field in
            guard let value = parse(field) else { throw invalid("Unknown --clear field: \(field)") }
            return value
        }
    }
}
