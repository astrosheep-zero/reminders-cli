import Foundation
import ReminderCore

extension Arguments {
    mutating func query() throws -> ReminderQuery {
        var query = ReminderQuery()
        query.text = try take("text")
        query.matching = try typed("matching", SearchMatching.init(rawValue:))
        query.list = try take("list")
        query.smartList = try take("smart-list")
        let tags = try csv("tag"), excluded = try csv("exclude-tag")
        query.tags = tags.isEmpty ? nil : tags
        query.excludeTags = excluded.isEmpty ? nil : excluded
        query.tagMatch = try typed("tag-match", MatchMode.init(rawValue:))
        query.includeCompleted = try bool("include-completed") ?? false
        query.completed = try bool("completed")
        query.flagged = try bool("flagged")
        query.urgent = try bool("urgent")
        query.repeating = try bool("repeating")
        query.hasLocation = try bool("has-location")
        query.hasDueDate = try bool("has-due")
        query.priority = try typed("priority", Priority.init(rawValue:))
        query.due = try date("due")
        query.dueFrom = try date("due-from")
        query.dueBefore = try date("due-before")
        let today = try bool("today"), overdue = try bool("overdue")
        guard today != false, overdue != false else { throw invalid("Invalid boolean for --today/--overdue") }
        query.today = today == true
        query.overdue = overdue == true
        query.section = try take("section")
        query.hasSection = try bool("has-section")
        let assignees = try many("assignee")
        query.assignees = assignees.isEmpty ? nil : assignees
        query.hasAssignee = try bool("has-assignee")
        query.parent = try take("parent")
        let subtasks = try bool("subtasks"), hasParent = try bool("has-parent")
        guard subtasks == nil || hasParent == nil else { throw invalid("Use --subtasks or --has-parent/--no-parent/--top-level, not both") }
        guard subtasks != false else { throw invalid("Invalid boolean for --subtasks") }
        query.hasParent = subtasks == true ? true : hasParent
        query.hasChildren = try bool("has-children")
        query.sort = try typed("sort", QuerySort.init(rawValue:))
        query.reverse = try bool("reverse") ?? false
        query.limit = try int("limit") ?? query.limit
        query.offset = try int("offset") ?? query.offset
        return query
    }

    mutating func reminderPatch(attachments: AttachmentBudget, targets: Int = 1, edit: Bool) throws -> ReminderPatch {
        var patch = ReminderPatch()
        var clears = Set<String>()
        if edit {
            let fields = try csv("clear").map { $0 == "recurrence" ? "repeat" : Self.key($0) }
            clears = Set(fields)
            guard clears.count == fields.count else { throw invalid("Duplicate --clear field") }
            patch.title = try take("title").map(Change.set) ?? .absent
            patch.removeImageIDs = try many("remove-image")
            try patch.removeImageIDs.forEach(Validation.name)
        }
        func change<T>(_ key: String, _ value: T?) throws -> Change<T> {
            if clears.remove(key) != nil {
                guard value == nil else { throw invalid("Cannot set and clear \(key)") }
                return .clear
            }
            return value.map(Change.set) ?? .absent
        }
        patch.listID = try take("list").map(Change.set) ?? .absent
        patch.notes = try change("notes", take("notes"))
        patch.due = try change("due", date("due"))
        patch.start = try change("start", date("start"))
        patch.recurrence = try change("repeat", recurrence())
        let alerts = try csv("alert").map { try Self.alertOffset($0) }
        patch.alerts = try change("alert", alerts.isEmpty ? nil : alerts)
        patch.location = try change("location", location())
        let phones = try many("contact-phone"), emails = try many("contact-email")
        patch.contact = try change("contact", phones.isEmpty && emails.isEmpty ? nil : ContactAlert(phones: phones, emails: emails))
        patch.url = try change("url", take("url"))
        patch.priority = try change("priority", typed("priority", Priority.init(rawValue:)))
        patch.flagged = try change("flagged", bool("flagged"))
        patch.urgent = try change("urgent", bool("urgent"))
        patch.completed = try change("completed", bool("completed"))
        let tags = try csv("tag")
        patch.tags = try change("tag", tags.isEmpty ? nil : tags)
        if edit {
            patch.addTags = try csv("add-tag")
            patch.removeTags = try csv("remove-tag")
            if !patch.addTags.isEmpty || !patch.removeTags.isEmpty {
                guard patch.tags == .absent else { throw invalid("Cannot combine --tag/--clear tag with --add-tag/--remove-tag") }
                try Validation.tags(patch.addTags + patch.removeTags)
                let removed = Set(patch.removeTags.map { $0.lowercased() })
                guard patch.addTags.allSatisfy({ !removed.contains($0.lowercased()) }) else {
                    throw invalid("Cannot add and remove the same tag")
                }
            }
        }
        patch.parentID = try change("parent", take("parent"))
        patch.sectionID = try change("section", take("section"))
        patch.assigneeID = try change("assignee", take("assignee"))
        patch.position = try position().map(Change.set) ?? .absent
        guard clears.isEmpty else { throw invalid("Unknown --clear field: \(clears.sorted().joined(separator: ", "))") }
        patch.addImages = try attachments.load(many("image"), copies: targets)
        guard !edit || patch != ReminderPatch() else { throw invalid("edit requires a change") }
        return patch
    }

    private mutating func date(_ key: String) throws -> ReminderDate? { try take(key).map(ReminderDate.init(iso8601:)) }

    mutating func position() throws -> Position? {
        let first = try bool("first"), last = try bool("last")
        let before = try take("before"), after = try take("after")
        guard first != false, last != false else { throw invalid("Invalid boolean for --first/--last") }
        let chosen = [first == true ? "first" : nil, last == true ? "last" : nil, before, after].compactMap { $0 }
        guard chosen.count <= 1 else { throw invalid("Choose at most one of --first, --last, --before, or --after") }
        if first == true { return .first }
        if last == true { return .last }
        guard let neighbor = before ?? after else { return nil }
        try Validation.name(neighbor)
        return before == nil ? .after(neighbor) : .before(neighbor)
    }

    private mutating func recurrence() throws -> Recurrence? {
        guard let frequency = try typed("repeat", Frequency.init(rawValue:)) else { return nil }
        let interval = try int("every") ?? 1
        let weekdays = try csv("weekdays").map { text in
            let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            let prefix = text.dropLast(3), ordinal = Int(prefix)
            guard let index = names.firstIndex(of: String(text.suffix(3))), prefix.isEmpty || ordinal != nil else {
                throw invalid("Invalid weekday: \(text)")
            }
            return RecurrenceDay(Weekday(rawValue: index + 1)!, ordinal: ordinal)
        }
        let days = try csvIntegers("month-days"), months = try csvIntegers("months")
        let count = try int("count"), until = try take("until").map(CalendarDate.init(iso8601:))
        guard count == nil || until == nil else { throw invalid("Use --count or --until, not both") }
        return Recurrence(frequency: frequency, interval: interval, weekdays: weekdays, monthDays: days,
                          months: months, end: count.map(RecurrenceEnd.count) ?? until.map(RecurrenceEnd.until))
    }

    private mutating func location() throws -> LocationAlert? {
        let car = try take("car"), place = try take("place")
        guard car == nil || place == nil else { throw invalid("Use --car or --place, not both") }
        if let car {
            guard car == "in" || car == "out" else { throw invalid("--car expects in or out") }
            return car == "in" ? .gettingInCar : .gettingOutOfCar
        }
        guard let place else { return nil }
        try Validation.name(place)
        guard let lat = try decimal("lat"), let lon = try decimal("lon") else {
            throw invalid("--place requires --lat and --lon")
        }
        return try .place(title: place, latitude: lat, longitude: lon, radius: decimal("radius") ?? 100,
                          address: take("address"), when: typed("when", LocationTrigger.init(rawValue:)) ?? .arriving)
    }

    static func alertOffset(_ text: String, allowsMinutes: Bool = true) throws -> EarlyAlert {
        let units: [String: AlertUnit] = ["m": .minutes, "h": .hours, "d": .days, "w": .weeks, "mo": .months]
        let digits = text.prefix { $0.isASCII && $0.isNumber }
        guard let value = Int(digits), value > 0, let unit = units[String(text.dropFirst(digits.count))], allowsMinutes || unit != .minutes else {
            throw invalid("Invalid offset: \(text) (expected a positive number with \(allowsMinutes ? "m, " : "")h, d, w, or mo)")
        }
        return EarlyAlert(before: value, unit: unit)
    }
}
