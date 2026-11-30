import Foundation
import ReminderCore

extension Arguments {
    static let containerFamilies: Set<String> = ["lists", "sections", "groups", "tags", "smart-lists", "templates"]
    /// A guessed subcommand (`groups rename`, `lists create`) names the real verb instead of the bare failure.
    static func containerHint(_ family: String, _ sub: String) -> Failure {
        let fix: String? = switch sub {
        case "create", "new":
            family == "tags" ? "Tags are created with --tag on 'reminder add' or 'reminder edit'" : "Use 'reminder \(family) add ...'"
        case "rename", "update", "modify", "set": "Use 'reminder \(family) edit <target> --name <new-name>'"
        case "rm", "remove", "del": "Use 'reminder \(family) delete <target> --yes'"
        default: nil
        }
        return invalid("Unknown '\(family)' subcommand '\(sub)'. " + (fix.map { $0 + "." } ?? "Run 'reminder \(family) --help'."))
    }

    mutating func container(_ name: String) throws -> Command {
        switch name {
        case let family where Self.containerFamilies.contains(family):
            if let sub = positionals.first { throw Self.containerHint(family, sub) }
            let scope = name == "smart-lists" ? CatalogScope.smartLists : CatalogScope(rawValue: name)!
            let list = scope == .sections ? try take("list") : nil
            try finish(0...0, name)
            return .catalog(scope, list: list)
        case "lists add", "lists edit":
            let target = try target()
            var patch = ListPatch()
            patch.color = try take("color")
            patch.icon = try take("icon")
            patch.groupID = try take("group")
            patch.pinned = try bool("pinned")
            patch.kind = try choice("kind", ListKind.self)
            patch.sort = try choice("sort", ListSort.self)
            patch.reverse = try bool("reverse")
            patch.position = try position()
            if name == "lists add" {
                if patch.reverse != nil && patch.sort == nil { throw invalid("--reverse requires --sort") }
                let fields = ListFields(name: target, color: patch.color, icon: patch.icon, groupID: patch.groupID,
                    pinned: patch.pinned ?? false, kind: patch.kind ?? .standard, sort: patch.sort ?? .manual,
                    reverse: patch.reverse ?? false, position: patch.position)
                try Validation.list(fields)
                return .list(.create(fields))
            }
            patch.name = try take("name")
            let clear = try clearFields { ListClear(rawValue: $0 == "group" ? "groupID" : $0) }
            try noUnknownOptions(name)
            try patch.validate(clear: clear)
            return .list(.update(target, patch, clear: clear))
        case "sections add", "sections edit":
            let target = try target(), list = try require("list"), position = try position()
            if name == "sections add" { return .section(.create(list: list, name: target, position: position)) }
            let patch = try SectionPatch(name: take("name"), position: position)
            try noUnknownOptions(name)
            try patch.validate()
            return .section(.update(list: list, section: target, patch: patch))
        case "groups add": return .group(.create(try target()))
        case "groups edit":
            guard let newName = try take("name") else { try noUnknownOptions(name); throw invalid("--name is required") }
            return try .group(.rename(target(), name: newName))
        case "tags edit":
            guard let newName = try take("name") else { try noUnknownOptions(name); throw invalid("--name is required") }
            try Validation.tags([newName])
            return try .tag(.rename(target(), name: newName))
        case "smart-lists add", "smart-lists edit":
            let target = try target()
            var patch = SmartListPatch()
            patch.color = try take("color")
            patch.icon = try take("icon")
            patch.match = try choice("match", MatchMode.self)
            patch.filters = try smartFilters()
            if name == "smart-lists add" {
                try Validation.filters(patch.filters)
                return .smartList(.create(SmartListDraft(name: target, color: patch.color, icon: patch.icon, match: patch.match ?? .all, filters: patch.filters)))
            }
            patch.name = try take("name")
            let clear = try clearFields { SmartListClear(rawValue: ["tag": "tags", "due": "date", "priority": "priorities", "list": "lists"][$0] ?? $0) }
            try noUnknownOptions(name)
            try patch.validate(clear: clear)
            return .smartList(.update(target, patch, clear: clear))
        case "templates add": return try .template(.create(name: target(), list: require("from-list"), includeCompleted: bool("include-completed") ?? false))
        case "templates use": return try .template(.use(target(), newListName: take("name")))
        case "lists delete", "lists clear-completed", "sections delete", "groups delete", "tags delete", "smart-lists delete", "templates delete":
            guard try bool("yes") == true else { throw invalid("\(name) requires -y or --yes") }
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
        default: throw CommandHint.command(name)
        }
    }

    private mutating func smartFilters() throws -> [SmartFilter] {
        var filters: [SmartFilter] = []
        let tags = try csv("tag"), match = try choice("tag-match", MatchMode.self)
        guard match == nil || !tags.isEmpty else { throw invalid("--tag-match requires --tag") }
        if !tags.isEmpty { filters.append(.tags(tags, match: match ?? .all)) }
        if let date = try smartDate() { filters.append(.date(date)) }
        let priorities = try csv("priority").map { text in
            guard let value = Priority(rawValue: text), value != .none else {
                throw invalid("Invalid --priority '\(text)'. Expected one of: low, medium, high.")
            }
            return value
        }
        if !priorities.isEmpty { filters.append(.priorities(priorities)) }
        if let flagged = try bool("flagged") { filters.append(.flagged(flagged)) }
        let lists = try many("list")
        if !lists.isEmpty { filters.append(.lists(lists)) }
        let location = try bool("has-location"), car = try choice("car", ["in": LocationFilter.gettingInCar, "out": .gettingOutOfCar])
        guard location == nil || (location == false && car == nil) else { throw invalid("Smart lists accept either --no-location or --car in|out") }
        if location == false { filters.append(.location(.none)) }
        if let car { filters.append(.location(car)) }
        return filters
    }

    private mutating func smartDate() throws -> DateFilter? {
        let has = try bool("has-due"), day = try take("due").map(CalendarDate.init(iso8601:))
        let from = try take("due-from").map(CalendarDate.init(iso8601:)), before = try take("due-before").map(CalendarDate.init(iso8601:))
        let future = try take("due-in"), past = try take("due-past")
        let modes = [has != nil, day != nil, from != nil || before != nil, future != nil, past != nil]
        guard modes.filter({ $0 }).count <= 1 else { throw invalid("Choose one smart-list due-date mode") }
        if let has { return has ? .some(.any) : .some(.none) }
        if let day { return .range(from: day, before: try day.addingDays(1)) }
        if from != nil || before != nil { return .range(from: from, before: before) }
        if let text = future ?? past {
            let offset = try Self.alertOffset(text, allowsMinutes: false)
            return .relative(past: past == nil ? 0 : offset.before, future: future == nil ? 0 : offset.before, unit: offset.unit)
        }
        return nil
    }

    private mutating func clearFields<T>(_ parse: (String) -> T?) throws -> [T] {
        try csv("clear").map { field in
            guard let value = parse(field) else { throw invalid("Unknown --clear field: \(field)") }
            return value
        }
    }
}
