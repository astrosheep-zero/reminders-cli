import Foundation
import ReminderCore

extension Arguments {
    mutating func query() throws -> ReminderQuery {
        var query = ReminderQuery()
        query.text = take("text")
        query.matching = try typed("matching", SearchMatching.init(rawValue:))
        query.list = take("list")
        query.smartList = take("smart-list")
        let tags = try list("tag"), excluded = try list("exclude-tag")
        query.tags = tags.isEmpty ? nil : tags
        query.excludeTags = excluded.isEmpty ? nil : excluded
        query.tagMatch = try typed("tag-match", MatchMode.init(rawValue:))
        query.includeCompleted = bool("include-completed") ?? false
        query.completed = bool("completed")
        query.flagged = bool("flagged")
        query.urgent = bool("urgent")
        query.repeating = bool("repeating")
        query.hasLocation = bool("has-location")
        query.hasDueDate = bool("has-due")
        query.limit = try typed("limit", Int.init) ?? query.limit
        query.offset = try typed("offset", Int.init) ?? query.offset
        return query
    }

    mutating func reminderPatch(attachments: AttachmentBudget, targets: Int = 1, edit: Bool) throws -> ReminderPatch {
        var patch = ReminderPatch()
        var clears = Set<String>()
        if edit {
            let fields = try list("clear")
            clears = Set(fields)
            guard clears.count == fields.count else { throw invalid("Duplicate --clear field") }
            patch.title = take("title").map(Change.set) ?? .absent
            patch.removeImageIDs = try list("remove-image")
            try patch.removeImageIDs.forEach(Validation.name)
        }
        func change<T>(_ key: String, _ value: T?) throws -> Change<T> {
            if clears.remove(key) != nil {
                guard value == nil else { throw invalid("Cannot set and clear \(key)") }
                return .clear
            }
            return value.map(Change.set) ?? .absent
        }
        patch.listID = take("list").map(Change.set) ?? .absent
        patch.notes = try change("notes", take("notes"))
        patch.due = try change("due", take("due").map(ReminderDate.init(iso8601:)))
        patch.start = try change("start", take("start").map(ReminderDate.init(iso8601:)))
        patch.recurrence = try change("recurrence", recurrence())
        let alerts = try list("alert").map(Self.alert)
        patch.earlyAlerts = try change("alerts", alerts.isEmpty ? nil : alerts)
        patch.location = try change("location", location())
        let phones = try list("contact-phone"), emails = try list("contact-email")
        patch.contact = try change("contact", phones.isEmpty && emails.isEmpty ? nil : ContactAlert(phones: phones, emails: emails))
        patch.url = try change("url", take("url"))
        patch.priority = try change("priority", typed("priority", Priority.init(rawValue:)))
        patch.flagged = try change("flagged", bool("flagged"))
        patch.urgent = try change("urgent", bool("urgent"))
        patch.completed = try change("completed", bool("completed"))
        let tags = try list("tag")
        patch.tags = try change("tags", tags.isEmpty ? nil : tags)
        patch.parentID = try change("parent", take("parent"))
        patch.sectionID = try change("section", take("section"))
        patch.assigneeID = try change("assignee", take("assignee"))
        patch.position = try position().map(Change.set) ?? .absent
        guard clears.isEmpty else { throw invalid("Unknown --clear field: \(clears.sorted().joined(separator: ", "))") }
        patch.addImages = try attachments.load(list("image"), copies: targets)
        guard !edit || patch != ReminderPatch() else { throw invalid("edit requires a change") }
        return patch
    }

    mutating func position() throws -> Position? {
        let before = take("before"), after = take("after")
        guard before == nil || after == nil else { throw invalid("Use --before or --after, not both") }
        if let before { try Validation.name(before); return .before(before) }
        if let after { try Validation.name(after); return .after(after) }
        return nil
    }

    private mutating func recurrence() throws -> Recurrence? {
        guard let frequency = try typed("repeat", Frequency.init(rawValue:)) else { return nil }
        let interval = try typed("every", Int.init) ?? 1
        let weekdays = try list("weekdays").map { text in
            let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            let prefix = text.dropLast(3), ordinal = Int(prefix)
            guard let index = names.firstIndex(of: String(text.suffix(3))), prefix.isEmpty || ordinal != nil else {
                throw invalid("Invalid weekday: \(text)")
            }
            return RecurrenceDay(Weekday(rawValue: index + 1)!, ordinal: ordinal)
        }
        func integer(_ text: String) throws -> Int {
            guard let value = Int(text) else { throw invalid("Expected recurrence integer: \(text)") }
            return value
        }
        let days = try list("month-days").map(integer), months = try list("months").map(integer)
        let count = try typed("count", Int.init), until = try take("until").map(CalendarDate.init(iso8601:))
        guard count == nil || until == nil else { throw invalid("Use --count or --until, not both") }
        return Recurrence(frequency: frequency, interval: interval, weekdays: weekdays, monthDays: days,
                          months: months, end: count.map(RecurrenceEnd.count) ?? until.map(RecurrenceEnd.until))
    }

    private mutating func location() throws -> LocationAlert? {
        let car = take("car"), place = take("place")
        guard car == nil || place == nil else { throw invalid("Use --car or --place, not both") }
        if let car {
            switch car {
            case "in": return .gettingInCar
            case "out": return .gettingOutOfCar
            default: throw invalid("--car expects in or out")
            }
        }
        guard let place else { return nil }
        try Validation.name(place)
        guard let lat = try typed("lat", Double.init), let lon = try typed("lon", Double.init) else {
            throw invalid("--place requires --lat and --lon")
        }
        return .place(title: place, latitude: lat, longitude: lon, radius: try typed("radius", Double.init) ?? 100,
                      address: take("address"), when: try typed("when", LocationTrigger.init(rawValue:)) ?? .arriving)
    }

    private static func alert(_ text: String) throws -> EarlyAlert {
        let units: [String: AlertUnit] = ["m": .minutes, "h": .hours, "d": .days, "w": .weeks, "mo": .months]
        let digits = text.prefix(while: \.isASCII).prefix(while: \.isNumber)
        guard let value = Int(digits), value > 0, let unit = units[String(text.dropFirst(digits.count))] else {
            throw invalid("Invalid alert: \(text) (expected a positive offset such as 30m or 1mo)")
        }
        return EarlyAlert(before: value, unit: unit)
    }
}
