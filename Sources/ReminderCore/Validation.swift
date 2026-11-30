import Foundation

public enum Validation {
    public static func query(_ query: ReminderQuery) throws {
        guard query.limit > 0, query.offset >= 0 else { throw Failure(.invalidInput, "Limit must be positive and offset nonnegative") }
        if let text = query.text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw Failure(.invalidInput, "Search text must not be empty")
        }
        guard query.matching == nil || query.text != nil else { throw Failure(.invalidInput, "Matching requires text") }
        try tags((query.tags ?? []) + (query.excludeTags ?? []))
        guard query.tagMatch == nil || !(query.tags ?? []).isEmpty else { throw Failure(.invalidInput, "Tag match requires included tags") }
        let dueFilters = [query.due, query.dueFrom, query.dueBefore].compactMap { $0 }
        try dueFilters.forEach(date)
        if query.due != nil && dueFilters.count > 1 { throw Failure(.invalidInput, "Due cannot be combined with due bounds") }
        if let from = query.dueFrom, let before = query.dueBefore, !(from < before) {
            throw Failure(.invalidInput, "Due-from must precede due-before")
        }
        if !dueFilters.isEmpty && query.hasDueDate == false { throw Failure(.invalidInput, "Due filters conflict with no-due") }
        if (query.today || query.overdue) && !dueFilters.isEmpty { throw Failure(.invalidInput, "--today/--overdue conflict with explicit due filters") }
        if (query.today || query.overdue) && query.hasDueDate == false { throw Failure(.invalidInput, "Due filters conflict with no-due") }
        try [query.section, query.parent].compactMap { $0 }.forEach(name)
        try (query.assignees ?? []).forEach(name)
        if query.section != nil && query.hasSection == false { throw Failure(.invalidInput, "Section filter conflicts with no-section") }
        if !(query.assignees ?? []).isEmpty && query.hasAssignee == false {
            throw Failure(.invalidInput, "Assignee filter conflicts with no-assignee")
        }
        if query.parent != nil && query.hasParent == false { throw Failure(.invalidInput, "Parent filter conflicts with no-parent") }
        if query.reverse && query.sort == nil { throw Failure(.invalidInput, "--reverse requires --sort") }
        if query.smartList != nil && (!dueFilters.isEmpty || query.today || query.overdue || query.priority != nil || query.completed != nil || query.text != nil
            || query.matching != nil || query.tags != nil || query.excludeTags != nil || query.tagMatch != nil || query.list != nil
            || query.flagged != nil || query.urgent != nil || query.repeating != nil || query.hasLocation != nil || query.hasDueDate != nil
            || query.section != nil || query.hasSection != nil || !(query.assignees ?? []).isEmpty || query.hasAssignee != nil
            || query.parent != nil || query.hasParent != nil || query.hasChildren != nil) {
            throw Failure(.invalidInput, "Smart list cannot be combined with search criteria")
        }
    }

    static var civilCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
    public static func date(_ date: CalendarDate) throws { _ = try instant(date) }
    static func instant(_ date: CalendarDate) throws -> Date {
        let calendar = civilCalendar, components = DateComponents(year: date.year, month: date.month, day: date.day)
        guard (1...9999).contains(date.year), (1...12).contains(date.month), (1...31).contains(date.day),
              let instant = calendar.date(from: components), calendar.dateComponents([.year, .month, .day], from: instant) == components else {
            throw Failure(.invalidInput, "Invalid Gregorian date")
        }
        return instant
    }
    public static func date(_ date: ReminderDate) throws {
        try self.date(date.day)
        if case .localDateTime(_, let h, let m, let s) = date, !(0...23).contains(h) || !(0...59).contains(m) || !(0...59).contains(s) {
            throw Failure(.invalidInput, "Invalid local time")
        }
    }
    public static func recurrence(_ rule: Recurrence, due: ReminderDate) throws {
        guard rule.interval > 0, rule.monthDays.allSatisfy({ (-31...31).contains($0) && $0 != 0 }),
              rule.months.allSatisfy({ (1...12).contains($0) }) else {
            throw Failure(.invalidInput, "Invalid recurrence interval, month or day")
        }
        let ordinals = rule.weekdays.compactMap(\.ordinal)
        let allowed = rule.frequency == .monthly ? -5...5 : -53...53
        if !ordinals.isEmpty && (!(rule.frequency == .monthly || rule.frequency == .yearly) || ordinals.contains { $0 == 0 || !allowed.contains($0) }) {
            throw Failure(.invalidInput, "Invalid recurrence weekday ordinal")
        }
        if case .count(let count) = rule.end, count <= 0 { throw Failure(.invalidInput, "Repeat count must be positive") }
        if case .until(let day) = rule.end {
            try date(day)
            guard day >= due.day else { throw Failure(.invalidInput, "Repeat end precedes due date") }
        }
    }
    public static func fields(_ f: ReminderFields, images: [ImageInput] = [], listRequired: Bool = true) throws {
        try name(f.title)
        guard !listRequired || !f.listID.isEmpty else { throw Failure(.invalidInput, "List is required") }
        try [f.due, f.start].compactMap { $0 }.forEach(date)
        if let due = f.due, let start = f.start, due < start {
            throw Failure(.invalidInput, "Start is after due date")
        }
        if let recurrence = f.recurrence {
            guard let due = f.due else { throw Failure(.invalidInput, "Repeat requires due date") }
            try self.recurrence(recurrence, due: due)
        }
        guard f.alerts.isEmpty || f.due != nil, f.alerts.allSatisfy({ $0.before > 0 }) else {
            throw Failure(.invalidInput, "Early alerts require a due date and positive offset")
        }
        guard !f.urgent || f.due?.hasTime == true else { throw Failure(.invalidInput, "Urgent requires a timed due date") }
        if case .place(_, let lat, let lon, let radius, _, _) = f.location {
            guard lat.isFinite, lon.isFinite, radius.isFinite, (-90...90).contains(lat),
                  (-180...180).contains(lon), radius > 0 else { throw Failure(.invalidInput, "Invalid location") }
        }
        if let contact = f.contact {
            guard !contact.phones.isEmpty || !contact.emails.isEmpty,
                  (contact.phones + contact.emails).allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw Failure(.invalidInput, "Contact alert needs explicit phone or email")
            }
        }
        if let url = f.url, URL(string: url)?.scheme == nil { throw Failure(.invalidInput, "URL needs a scheme") }
        try tags(f.tags)
        for image in images {
            guard !image.bytes.isEmpty, image.bytes.count <= 16 * 1024 * 1024,
                  !image.fileName.isEmpty, image.fileName == (image.fileName as NSString).lastPathComponent,
                  image.fileName != ".", image.fileName != "..", !image.fileName.contains("\0"),
                  !image.contentType.isEmpty else { throw Failure(.invalidInput, "Invalid image bytes or metadata") }
        }
    }
    public static func tags(_ tags: [String]) throws {
        guard tags.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("#") && !$0.contains(where: \.isWhitespace) && !$0.contains("\0") }) else {
            throw Failure(.invalidInput, "Tags must be nonempty, without #, NUL or whitespace")
        }
    }
    public static func name(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !value.contains("\0") else {
            throw Failure(.invalidInput, "Name must not be empty or contain NUL")
        }
    }
    public static func list(_ fields: ListFields) throws {
        if fields.sort == .manual && fields.reverse { throw Failure(.invalidInput, "Manual list sort cannot be reversed") }
        try appearance(name: fields.name, color: fields.color, icon: fields.icon)
    }
    static func appearance(name: String?, color: String?, icon: String?) throws {
        if let name { try self.name(name) }
        if let color {
            let names = ["red", "orange", "yellow", "green", "light-blue", "blue", "indigo", "pink", "purple", "brown", "gray", "rose"]
            let hex = color.count == 7 && color.first == "#" && color.dropFirst().allSatisfy(\.isHexDigit)
            guard names.contains(color) || hex else { throw Failure(.invalidInput, "Invalid list color") }
        }
        if let icon { try self.name(icon) }
    }
    public static func filters(_ filters: [SmartFilter]) throws {
        guard !filters.isEmpty else { throw Failure(.invalidInput, "Smart lists require at least one filter") }
        var families = Set<SmartFilter.Family>()
        for filter in filters {
            guard let family = filter.family else { throw Failure(.unsupported, "Unknown smart filters are read-only") }
            guard families.insert(family).inserted else { throw Failure(.invalidInput, "Duplicate smart-filter family \(family.rawValue)") }
            switch filter {
            case .tags(let values, _): try tags(values)
            case .priorities(let values):
                guard !values.contains(.none) else { throw Failure(.invalidInput, "Smart-filter priorities must be low, medium or high") }
            case .date(.range(let from, let before)):
                guard from != nil || before != nil else { throw Failure(.invalidInput, "Date range needs a bound") }
                try [from, before].compactMap { $0 }.forEach(date)
                if let from, let before, from >= before { throw Failure(.invalidInput, "Empty date range") }
            case .date(.relative(let past, let future, let unit)):
                guard past >= 0, future >= 0, (past > 0) != (future > 0), unit != .minutes else {
                    throw Failure(.invalidInput, "Relative range requires one positive direction and hour/day/week/month units")
                }
            default: break
            }
        }
    }
}
