import Foundation
import CryptoKit

public enum Change<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    case absent, set(Value), clear
    public func applying(to value: Value?, cleared: Value? = nil) -> Value? {
        switch self { case .absent: value; case .set(let new): new; case .clear: cleared }
    }
}

/// Civil Gregorian components, never an absolute instant or an implicit timezone conversion.
public struct CalendarDate: Codable, Sendable, Equatable, Comparable {
    public var year: Int
    public var month: Int
    public var day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) { self.year = year; self.month = month; self.day = day }
    public static func < (lhs: Self, rhs: Self) -> Bool { (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day) }
    public var iso8601: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public init(iso8601 text: String) throws {
        guard case .date(let day) = try ReminderDate(iso8601: text) else { throw Failure(.invalidInput, "Expected YYYY-MM-DD: \(text)") }
        self = day
    }
    public init(from decoder: Decoder) throws { try self.init(iso8601: decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { try iso8601.encode(to: encoder) }
    public func addingDays(_ days: Int) throws -> Self {
        let calendar = Validation.civilCalendar
        guard let shifted = calendar.date(byAdding: .day, value: days, to: try Validation.instant(self)) else {
            throw Failure(.invalidInput, "Invalid civil date")
        }
        let parts = calendar.dateComponents([.era, .year, .month, .day], from: shifted)
        guard parts.era == 1, (1...9999).contains(parts.year!) else { throw Failure(.invalidInput, "Civil date is out of range") }
        return Self(parts.year!, parts.month!, parts.day!)
    }
}
public enum ReminderDate: Codable, Sendable, Equatable, Comparable {
    case date(CalendarDate)
    case localDateTime(CalendarDate, hour: Int, minute: Int, second: Int)
    public var day: CalendarDate {
        switch self { case .date(let date), .localDateTime(let date, _, _, _): date }
    }
    public var hasTime: Bool { if case .localDateTime = self { true } else { false } }
    /// Orders civil day then wall-clock time; a date-only value sorts at 00:00:00.
    private var sortKey: (CalendarDate, Int, Int, Int) {
        switch self {
        case .date(let day): (day, 0, 0, 0)
        case .localDateTime(let day, let hour, let minute, let second): (day, hour, minute, second)
        }
    }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.sortKey < rhs.sortKey }
    public var iso8601: String {
        guard case .localDateTime(let day, let h, let m, let s) = self else { return day.iso8601 }
        return day.iso8601 + String(format: "T%02d:%02d:%02d", h, m, s)
    }
    public init(iso8601 text: String) throws {
        guard let match = text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})(?:T([0-9]{2}):([0-9]{2})(?::([0-9]{2}))?)?/) else {
            throw Failure(.invalidInput, "Expected civil ISO date or date-time without a timezone: \(text)")
        }
        let (_, y, m, d, hour, minute, second) = match.output
        let day = CalendarDate(Int(y)!, Int(m)!, Int(d)!)
        if let hour, let minute {
            self = .localDateTime(day, hour: Int(hour)!, minute: Int(minute)!, second: second.flatMap { Int($0) } ?? 0)
        } else { self = .date(day) }
        try Validation.date(self)
    }
    public init(from decoder: Decoder) throws { try self.init(iso8601: decoder.singleValueContainer().decode(String.self)) }
    public func encode(to encoder: Encoder) throws { try iso8601.encode(to: encoder) }
}

private enum TagKey: String, CodingKey {
    case kind, value, from, before, past, future, unit, match, key, payload, title, latitude, longitude, radius, address, when
}

private extension Encoder {
    func tagged(_ kind: String, fields: (TagKey, (any Encodable)?)...) throws {
        var c = container(keyedBy: TagKey.self)
        try c.encode(kind, forKey: .kind)
        for (key, value) in fields {
            if let value { try c.encode(value, forKey: key) }
        }
    }
    func tagged(_ kind: String, _ value: any Encodable) throws { try tagged(kind, fields: (.value, value)) }
}

public enum Priority: String, Codable, Sendable, CaseIterable { case none, low, medium, high }
public enum Frequency: String, Codable, Sendable { case hourly, daily, weekly, monthly, yearly }
public enum Weekday: Int, Codable, Sendable { case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday }
public struct RecurrenceDay: Codable, Sendable, Equatable {
    public var day: Weekday
    /// nil = every occurrence; signed ordinal in the month/year (never zero).
    public var ordinal: Int?
    public init(_ day: Weekday, ordinal: Int? = nil) { self.day = day; self.ordinal = ordinal }
}
public enum RecurrenceEnd: Codable, Sendable, Equatable {
    case count(Int), until(CalendarDate)
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TagKey.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "count": self = try .count(c.decode(Int.self, forKey: .value))
        case "until": self = try .until(c.decode(CalendarDate.self, forKey: .value))
        default: throw Failure(.invalidInput, "Unknown recurrence end")
        }
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .count(let n): try encoder.tagged("count", n)
        case .until(let day): try encoder.tagged("until", day)
        }
    }
}
public struct Recurrence: Codable, Sendable, Equatable {
    public var frequency: Frequency
    public var interval: Int
    public var weekdays: [RecurrenceDay]
    public var monthDays: [Int]
    public var months: [Int]
    public var end: RecurrenceEnd?
    public init(frequency: Frequency, interval: Int = 1, weekdays: [RecurrenceDay] = [],
                monthDays: [Int] = [], months: [Int] = [], end: RecurrenceEnd? = nil) {
        self.frequency = frequency; self.interval = interval; self.weekdays = weekdays
        self.monthDays = monthDays; self.months = months; self.end = end
    }
}
public enum AlertUnit: String, Codable, Sendable { case minutes, hours, days, weeks, months }
public struct EarlyAlert: Codable, Sendable, Equatable {
    public var before: Int
    public var unit: AlertUnit
    public init(before: Int, unit: AlertUnit) { self.before = before; self.unit = unit }
}
public enum LocationTrigger: String, Codable, Sendable { case arriving, leaving }
public enum LocationAlert: Codable, Sendable, Equatable {
    case place(title: String, latitude: Double, longitude: Double, radius: Double, address: String?, when: LocationTrigger)
    case gettingInCar, gettingOutOfCar
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TagKey.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "gettingInCar": self = .gettingInCar
        case "gettingOutOfCar": self = .gettingOutOfCar
        case "place":
            self = try .place(title: c.decode(String.self, forKey: .title), latitude: c.decode(Double.self, forKey: .latitude),
                longitude: c.decode(Double.self, forKey: .longitude), radius: c.decode(Double.self, forKey: .radius),
                address: c.decodeIfPresent(String.self, forKey: .address), when: c.decode(LocationTrigger.self, forKey: .when))
        default: throw Failure(.invalidInput, "Unknown location alert")
        }
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .gettingInCar: try encoder.tagged("gettingInCar")
        case .gettingOutOfCar: try encoder.tagged("gettingOutOfCar")
        case .place(let title, let latitude, let longitude, let radius, let address, let when):
            try encoder.tagged("place", fields: (.title, title), (.latitude, latitude), (.longitude, longitude),
                         (.radius, radius), (.address, address), (.when, when))
        }
    }
}
public struct ContactAlert: Codable, Sendable, Equatable {
    public var phones: [String]
    public var emails: [String]
    public init(phones: [String] = [], emails: [String] = []) { self.phones = phones; self.emails = emails }
}
/// Frontend supplies bytes, not a path which a permission-isolated worker might not read.
public struct ImageInput: Codable, Sendable, Equatable {
    public var fileName: String
    public var contentType: String
    public var bytes: Data
    public init(fileName: String, contentType: String, bytes: Data) {
        self.fileName = fileName; self.contentType = contentType; self.bytes = bytes
    }
}
public struct ImageAttachment: Codable, Sendable, Equatable {
    public var id: String
    public var fileName: String
    public var contentType: String
    public var byteCount: Int
    public init(id: String, fileName: String, contentType: String, byteCount: Int) {
        self.id = id; self.fileName = fileName; self.contentType = contentType; self.byteCount = byteCount
    }
}
public enum Position: Codable, Sendable, Equatable {
    case before(String), after(String)
    public var neighborID: String { switch self { case .before(let id), .after(let id): id } }
    public var isAfter: Bool { if case .after = self { true } else { false } }
    func relative(to id: String) -> Position { isAfter ? .after(id) : .before(id) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TagKey.self), id = try c.decode(String.self, forKey: .value)
        switch try c.decode(String.self, forKey: .kind) {
        case "before": self = .before(id)
        case "after": self = .after(id)
        default: throw Failure(.invalidInput, "Unknown position")
        }
    }
    public func encode(to encoder: Encoder) throws {
        try encoder.tagged(isAfter ? "after" : "before", neighborID)
    }
}

// Shared algorithms operate on the stored properties, not a nested payload.
protocol ReminderState {
    var title: String { get set }
    var listID: String { get set }
    var notes: String? { get set }
    var due: ReminderDate? { get set }
    var start: ReminderDate? { get set }
    var recurrence: Recurrence? { get set }
    var alerts: [EarlyAlert] { get set }
    var location: LocationAlert? { get set }
    var contact: ContactAlert? { get set }
    var url: String? { get set }
    var priority: Priority { get set }
    var flagged: Bool { get set }
    var urgent: Bool { get set }
    var completed: Bool { get set }
    var tags: [String] { get set }
    var parentID: String? { get set }
    var sectionID: String? { get set }
    var position: Position? { get set }
    var assigneeID: String? { get set }
}

public struct Reminder: Codable, Sendable, Equatable, ReminderState {
    public var id: String
    public var title: String
    public var listID: String
    public var notes: String?
    public var due: ReminderDate?
    public var start: ReminderDate?
    public var recurrence: Recurrence?
    public var alerts: [EarlyAlert]
    public var location: LocationAlert?
    public var contact: ContactAlert?
    public var url: String?
    public var priority: Priority
    public var flagged: Bool
    public var urgent: Bool
    public var completed: Bool
    public var tags: [String]
    public var parentID: String?
    public var sectionID: String?
    public var position: Position?
    public var assigneeID: String?
    public var images: [ImageAttachment]
    public var childIDs: [String]
    public var creationDate: Date?, lastModifiedDate: Date?, completionDate: Date?
    public init(id: String, title: String, listID: String, notes: String? = nil, due: ReminderDate? = nil,
                start: ReminderDate? = nil, recurrence: Recurrence? = nil, alerts: [EarlyAlert] = [],
                location: LocationAlert? = nil, contact: ContactAlert? = nil, url: String? = nil,
                priority: Priority = .none, flagged: Bool = false, urgent: Bool = false, completed: Bool = false,
                tags: [String] = [], parentID: String? = nil, sectionID: String? = nil, position: Position? = nil,
                assigneeID: String? = nil, images: [ImageAttachment] = [], childIDs: [String] = [],
                creationDate: Date? = nil, lastModifiedDate: Date? = nil, completionDate: Date? = nil) {
        self.id = id
        self.title = title
        self.listID = listID
        self.notes = notes
        self.due = due
        self.start = start
        self.recurrence = recurrence
        self.alerts = alerts
        self.location = location
        self.contact = contact
        self.url = url
        self.priority = priority
        self.flagged = flagged
        self.urgent = urgent
        self.completed = completed
        self.tags = tags
        self.parentID = parentID
        self.sectionID = sectionID
        self.position = position
        self.assigneeID = assigneeID
        self.images = images
        self.childIDs = childIDs
        self.creationDate = creationDate
        self.lastModifiedDate = lastModifiedDate
        self.completionDate = completionDate
    }
    public static let includeVersion = CodingUserInfoKey(rawValue: "includeReminderVersion")!
    private enum CodingKeys: String, CodingKey {
        case id, title, listID, notes, due, start, recurrence, alerts, location, contact, url, priority, flagged, urgent
        case completed, tags, parentID, sectionID, position, assigneeID, images, childIDs, creationDate, lastModifiedDate, completionDate
    }
    private enum VersionKey: String, CodingKey { case version }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(listID, forKey: .listID)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encodeIfPresent(due, forKey: .due)
        try c.encodeIfPresent(start, forKey: .start)
        try c.encodeIfPresent(recurrence, forKey: .recurrence)
        try c.encode(alerts, forKey: .alerts)
        try c.encodeIfPresent(location, forKey: .location)
        try c.encodeIfPresent(contact, forKey: .contact)
        try c.encodeIfPresent(url, forKey: .url)
        try c.encode(priority, forKey: .priority)
        try c.encode(flagged, forKey: .flagged)
        try c.encode(urgent, forKey: .urgent)
        try c.encode(completed, forKey: .completed)
        try c.encode(tags, forKey: .tags)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encodeIfPresent(sectionID, forKey: .sectionID)
        try c.encodeIfPresent(position, forKey: .position)
        try c.encodeIfPresent(assigneeID, forKey: .assigneeID)
        try c.encode(images, forKey: .images)
        try c.encode(childIDs, forKey: .childIDs)
        try c.encodeIfPresent(creationDate, forKey: .creationDate)
        try c.encodeIfPresent(lastModifiedDate, forKey: .lastModifiedDate)
        try c.encodeIfPresent(completionDate, forKey: .completionDate)
        if encoder.userInfo[Self.includeVersion] as? Bool == true {
            var receipt = encoder.container(keyedBy: VersionKey.self)
            try receipt.encode(version(), forKey: .version)
        }
    }
    /// SHA-256 of sorted-key JSON. Set-like collections are canonicalized; semantic order is preserved.
    public func version() throws -> String {
        var canonical = self
        canonical.creationDate = nil; canonical.lastModifiedDate = nil; canonical.completionDate = nil
        canonical.id = id.lowercased(); canonical.listID = listID.lowercased()
        canonical.parentID = parentID?.lowercased(); canonical.sectionID = sectionID?.lowercased()
        canonical.assigneeID = assigneeID?.lowercased()
        canonical.childIDs = childIDs.map { $0.lowercased() }.sorted()
        canonical.tags.sort()
        canonical.contact?.phones.sort(); canonical.contact?.emails.sort()
        canonical.recurrence?.monthDays.sort(); canonical.recurrence?.months.sort()
        canonical.recurrence?.weekdays.sort {
            ($0.day.rawValue, $0.ordinal ?? 0) < ($1.day.rawValue, $1.ordinal ?? 0)
        }
        canonical.alerts.sort { ($0.unit.rawValue, $0.before) < ($1.unit.rawValue, $1.before) }
        canonical.position = position.map { $0.relative(to: $0.neighborID.lowercased()) }
        canonical.images = images.map { image in var copy = image; copy.id = image.id.lowercased(); return copy }
            .sorted { ($0.id, $0.fileName, $0.contentType, $0.byteCount) < ($1.id, $1.fileName, $1.contentType, $1.byteCount) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try encoder.encode(canonical)).map { String(format: "%02x", $0) }.joined()
    }
}
public struct ReminderPatch: Codable, Sendable, Equatable {
    public var title: Change<String> = .absent
    public var listID: Change<String> = .absent
    public var notes: Change<String> = .absent
    public var due: Change<ReminderDate> = .absent
    public var start: Change<ReminderDate> = .absent
    public var recurrence: Change<Recurrence> = .absent
    public var alerts: Change<[EarlyAlert]> = .absent
    public var location: Change<LocationAlert> = .absent
    public var contact: Change<ContactAlert> = .absent
    public var url: Change<String> = .absent
    public var priority: Change<Priority> = .absent
    public var flagged: Change<Bool> = .absent
    public var urgent: Change<Bool> = .absent
    public var completed: Change<Bool> = .absent
    public var tags: Change<[String]> = .absent
    public var parentID: Change<String> = .absent
    public var sectionID: Change<String> = .absent
    public var position: Change<Position> = .absent
    public var assigneeID: Change<String> = .absent
    public var addImages: [ImageInput] = []
    public var removeImageIDs: [String] = []
    public init() {}
    fileprivate enum CodingKeys: String, CodingKey {
        case title, listID, notes, due, start, recurrence, alerts, location, contact, url
        case priority, flagged, urgent, completed, tags, parentID, sectionID, position, assigneeID, addImages, removeImageIDs
    }
    public func applying(to old: Reminder) throws -> Reminder { try applyingState(to: old) }
    public func draft(title: String) throws -> ReminderDraft {
        try applyingState(to: ReminderDraft(title: title, listID: "", images: addImages))
    }
    private func applyingState<T: ReminderState>(to old: T) throws -> T {
        guard title != .clear, listID != .clear else { throw Failure(.invalidInput, "Title and list cannot be cleared") }
        var f = old
        f.title = title.applying(to: f.title) ?? ""; f.listID = listID.applying(to: f.listID) ?? ""
        f.notes = notes.applying(to: f.notes); f.due = due.applying(to: f.due)
        f.start = start.applying(to: f.start); f.recurrence = recurrence.applying(to: f.recurrence)
        f.alerts = alerts.applying(to: f.alerts, cleared: []) ?? []
        f.location = location.applying(to: f.location); f.contact = contact.applying(to: f.contact)
        f.url = url.applying(to: f.url); f.priority = priority.applying(to: f.priority, cleared: Priority.none) ?? .none
        f.flagged = flagged.applying(to: f.flagged, cleared: false) ?? false
        f.urgent = urgent.applying(to: f.urgent, cleared: false) ?? false
        f.completed = completed.applying(to: f.completed, cleared: false) ?? false
        f.tags = tags.applying(to: f.tags, cleared: []) ?? []
        f.parentID = parentID.applying(to: f.parentID); f.sectionID = sectionID.applying(to: f.sectionID)
        f.position = position.applying(to: f.position); f.assigneeID = assigneeID.applying(to: f.assigneeID)
        return f
    }
}
// Synthesis still decodes every real field. Defaults are scoped to patch keys only;
// present nulls must fail, not turn into absence or an empty attachment directive.
private extension KeyedDecodingContainer where Key == ReminderPatch.CodingKeys {
    func decode<T>(_ type: Change<T>.Type, forKey key: Key) throws -> Change<T> {
        contains(key) ? try Change<T>(from: superDecoder(forKey: key)) : .absent
    }
    func decode<T: Decodable>(_ type: [T].Type, forKey key: Key) throws -> [T] {
        contains(key) ? try [T](from: superDecoder(forKey: key)) : []
    }
}
public struct ReminderDraft: Codable, Sendable, Equatable, ReminderState {
    public var title: String
    public var listID: String
    public var notes: String?, due: ReminderDate?, start: ReminderDate?, recurrence: Recurrence?
    public var alerts: [EarlyAlert] = []
    public var location: LocationAlert?, contact: ContactAlert?, url: String?
    public var priority: Priority = .none
    public var flagged = false, urgent = false, completed = false
    public var tags: [String] = []
    public var parentID: String?, sectionID: String?, position: Position?, assigneeID: String?
    public var images: [ImageInput]
    public init(title: String, listID: String, images: [ImageInput] = []) {
        self.title = title
        self.listID = listID
        self.images = images
    }
}
public enum SearchMatching: String, Codable, Sendable, Equatable { case exact, prefix, word }
public struct ReminderQuery: Codable, Sendable, Equatable {
    public var text: String?
    public var matching: SearchMatching?
    public var tags: [String]?
    public var excludeTags: [String]?
    public var tagMatch: MatchMode?
    public var list: String?
    public var smartList: String?
    public var includeCompleted: Bool = false
    public var completed: Bool?
    public var flagged: Bool?
    public var urgent: Bool?
    public var repeating: Bool?
    public var hasLocation: Bool?
    public var hasDueDate: Bool?
    public var priority: Priority?
    public var due: ReminderDate?, dueFrom: ReminderDate?, dueBefore: ReminderDate?
    public var limit: Int = 100
    public var offset: Int = 0
    public init() {}
    public var hasPostCriteria: Bool { priority != nil || due != nil || dueFrom != nil || dueBefore != nil }
    public func matchesPostCriteria(_ item: Reminder) -> Bool {
        if let priority, item.priority != priority { return false }
        if case .date(let day) = due, item.due?.day != day { return false }
        if let due, due.hasTime, item.due != due { return false }
        if let dueFrom, !(item.due.map { $0 >= dueFrom } ?? false) { return false }
        if let dueBefore, !(item.due.map { $0 < dueBefore } ?? false) { return false }
        return true
    }
}

public struct Member: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var isCurrentUser: Bool
    public init(id: String, name: String, isCurrentUser: Bool = false) {
        self.id = id; self.name = name; self.isCurrentUser = isCurrentUser
    }
}
public enum ListKind: String, Codable, Sendable { case standard, groceries }
public enum ListSort: String, Codable, Sendable { case manual, due, creation, priority, title }
public struct ListDraft: Codable, Sendable, Equatable {
    public var name: String
    public var color: String?
    public var icon: String?
    public var groupID: String?
    public var pinned: Bool
    public var kind: ListKind
    public var sort: ListSort
    public var position: Position?
    public init(name: String, color: String? = nil, icon: String? = nil, groupID: String? = nil,
                pinned: Bool = false, kind: ListKind = .standard, sort: ListSort = .manual, position: Position? = nil) {
        self.name = name; self.color = color; self.icon = icon; self.groupID = groupID
        self.pinned = pinned; self.kind = kind; self.sort = sort; self.position = position
    }
}
public enum ListClear: String, Codable, Sendable { case color, icon, groupID }
/// Omitted fields are preserved. Position is a write-only ordering directive, not stored state.
public struct ListPatch: Codable, Sendable, Equatable {
    public var name: String?, color: String?, icon: String?, groupID: String?
    public var pinned: Bool?
    public var kind: ListKind?
    public var sort: ListSort?
    public var position: Position?
    public init() {}
    public func validate(clear: [ListClear]) throws {
        guard self != ListPatch() || !clear.isEmpty else { throw Failure(.invalidInput, "List edit requires a change") }
        let optional: [ListClear: String] = [.color: color, .icon: icon, .groupID: groupID].compactMapValues { $0 }
        guard Set(clear).count == clear.count, Set(clear).isDisjoint(with: optional.keys) else {
            throw Failure(.invalidInput, "Duplicate or conflicting fields/clear")
        }
    }
    public func applying(to old: ReminderList, clear: [ListClear] = []) throws -> ListDraft {
        try validate(clear: clear)
        return ListDraft(name: name ?? old.name, color: clear.contains(.color) ? nil : color ?? old.color,
            icon: clear.contains(.icon) ? nil : icon ?? old.icon, groupID: clear.contains(.groupID) ? nil : groupID ?? old.groupID,
            pinned: pinned ?? old.pinned, kind: kind ?? old.kind, sort: sort ?? old.sort, position: position)
    }
}
public struct ReminderList: Codable, Sendable, Equatable {
    public var id: String, name: String
    public var color: String?, icon: String?, groupID: String?
    public var pinned: Bool, kind: ListKind, sort: ListSort, position: Position?
    public var isDefault: Bool, members: [Member]
    public init(id: String, name: String, color: String? = nil, icon: String? = nil, groupID: String? = nil,
                pinned: Bool = false, kind: ListKind = .standard, sort: ListSort = .manual, position: Position? = nil,
                isDefault: Bool = false, members: [Member] = []) {
        self.id = id
        self.name = name
        self.color = color
        self.icon = icon
        self.groupID = groupID
        self.pinned = pinned
        self.kind = kind
        self.sort = sort
        self.position = position
        self.isDefault = isDefault
        self.members = members
    }
}
public struct NamedEntity: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var color: String?, icon: String?
    public init(id: String, name: String, color: String? = nil, icon: String? = nil) {
        self.id = id; self.name = name; self.color = color; self.icon = icon
    }
}
/// Only supplied attributes are changed; position is a write-only directive.
public struct SectionPatch: Codable, Sendable, Equatable {
    public var name: String?
    public var position: Position?
    public init(name: String? = nil, position: Position? = nil) { self.name = name; self.position = position }
    public func validate() throws {
        guard name != nil || position != nil else { throw Failure(.invalidInput, "Section edit requires a change") }
        if let name { try Validation.name(name) }
    }
}
public struct Section: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var listID: String
    public var position: Position?
    public init(id: String, name: String, listID: String, position: Position? = nil) {
        self.id = id; self.name = name; self.listID = listID; self.position = position
    }
}
public struct Tag: Codable, Sendable, Equatable {
    public var name: String
    public var openCount: Int
    public var totalCount: Int
    public init(name: String, openCount: Int = 0, totalCount: Int = 0) {
        self.name = name; self.openCount = openCount; self.totalCount = totalCount
    }
}
public enum MatchMode: String, Codable, Sendable { case all, any }
public enum DateFilter: Codable, Sendable, Equatable {
    case none, any
    case range(from: CalendarDate?, before: CalendarDate?)
    case relative(past: Int, future: Int, unit: AlertUnit)
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TagKey.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "none": self = .none
        case "any": self = .any
        case "range":
            self = try .range(from: c.decodeIfPresent(CalendarDate.self, forKey: .from), before: c.decodeIfPresent(CalendarDate.self, forKey: .before))
        case "relative":
            self = try .relative(past: c.decode(Int.self, forKey: .past), future: c.decode(Int.self, forKey: .future), unit: c.decode(AlertUnit.self, forKey: .unit))
        default: throw Failure(.invalidInput, "Unknown date filter")
        }
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .none: try encoder.tagged("none")
        case .any: try encoder.tagged("any")
        case .range(let from, let before): try encoder.tagged("range", fields: (.from, from), (.before, before))
        case .relative(let past, let future, let unit): try encoder.tagged("relative", fields: (.past, past), (.future, future), (.unit, unit))
        }
    }
}
public enum LocationFilter: String, Codable, Sendable { case none, gettingInCar, gettingOutOfCar }
public enum SmartFilter: Codable, Sendable, Equatable {
    case tags([String], match: MatchMode)
    case date(DateFilter)
    case priorities([Priority])
    case flagged(Bool)
    case lists([String])
    case location(LocationFilter)
    /// Read preservation only; the backend must not reinterpret unknown native payloads.
    case unknown(key: String, payload: Data)
    public var family: SmartListClear? {
        switch self {
        case .tags: .tags
        case .date: .date
        case .priorities: .priorities
        case .flagged: .flagged
        case .lists: .lists
        case .location: .location
        case .unknown: nil
        }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TagKey.self)
        func read<T: Decodable>(_ type: T.Type) throws -> T { try c.decode(type, forKey: .value) }
        switch try c.decode(String.self, forKey: .kind) {
        case "tags": self = try .tags(read([String].self), match: c.decode(MatchMode.self, forKey: .match))
        case "date": self = try .date(read(DateFilter.self))
        case "priorities": self = try .priorities(read([Priority].self))
        case "flagged": self = try .flagged(read(Bool.self))
        case "lists": self = try .lists(read([String].self))
        case "location": self = try .location(read(LocationFilter.self))
        case "unknown": self = try .unknown(key: c.decode(String.self, forKey: .key), payload: c.decode(Data.self, forKey: .payload))
        default: throw Failure(.invalidInput, "Unknown smart filter")
        }
    }
    public func encode(to encoder: Encoder) throws {
        switch self {
        case .tags(let tags, let match): try encoder.tagged("tags", fields: (.value, tags), (.match, match))
        case .date(let filter): try encoder.tagged("date", filter)
        case .priorities(let priorities): try encoder.tagged("priorities", priorities)
        case .flagged(let flag): try encoder.tagged("flagged", flag)
        case .lists(let lists): try encoder.tagged("lists", lists)
        case .location(let location): try encoder.tagged("location", location)
        case .unknown(let key, let payload): try encoder.tagged("unknown", fields: (.key, key), (.payload, payload))
        }
    }
}
public struct SmartListDraft: Codable, Sendable, Equatable {
    public var name: String
    public var color: String?, icon: String?
    public var match: MatchMode
    public var filters: [SmartFilter]
    public init(name: String, color: String? = nil, icon: String? = nil, match: MatchMode = .all, filters: [SmartFilter]) {
        self.name = name; self.color = color; self.icon = icon; self.match = match; self.filters = filters
    }
}
public enum SmartListClear: String, Codable, Sendable, CaseIterable { case color, icon, tags, date, priorities, flagged, lists, location }
public struct SmartListPatch: Codable, Sendable, Equatable {
    public var name: String?, color: String?, icon: String?
    public var match: MatchMode?
    public var filters: [SmartFilter] = []
    public init() {}
    public func validate(clear: [SmartListClear]) throws {
        guard self != SmartListPatch() || !clear.isEmpty else { throw Failure(.invalidInput, "Smart-list edit requires a change") }
        let supplied = filters.compactMap(\.family) + (color == nil ? [] : [.color]) + (icon == nil ? [] : [.icon])
        guard Set(clear).count == clear.count, Set(clear).isDisjoint(with: supplied) else {
            throw Failure(.invalidInput, "Duplicate or conflicting set/clear fields")
        }
        try Validation.appearance(name: name, color: color, icon: icon)
        if !filters.isEmpty { try Validation.filters(filters) }
    }
    public func applying(to old: SmartList, clear: [SmartListClear] = []) throws -> SmartListDraft {
        try validate(clear: clear)
        let replacements = Dictionary(uniqueKeysWithValues: filters.compactMap { filter in filter.family.map { ($0, filter) } })
        let existing = Set(old.filters.compactMap(\.family))
        let retained = old.filters.filter { $0.family.map { !clear.contains($0) } ?? true }
        let merged = retained.map { $0.family.flatMap { replacements[$0] } ?? $0 }
            + SmartListClear.allCases.filter { !existing.contains($0) }.compactMap { replacements[$0] }
        let result = SmartListDraft(name: name ?? old.name,
            color: clear.contains(.color) ? nil : color ?? old.color, icon: clear.contains(.icon) ? nil : icon ?? old.icon,
            match: match ?? old.match, filters: merged)
        try Validation.appearance(name: result.name, color: result.color, icon: result.icon)
        try Validation.filters(result.filters)
        return result
    }
}
public struct SmartList: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var color: String?
    public var icon: String?
    public var match: MatchMode
    public var filters: [SmartFilter]
    public init(id: String, name: String, color: String? = nil, icon: String? = nil,
                match: MatchMode = .all, filters: [SmartFilter] = []) {
        self.id = id; self.name = name; self.color = color; self.icon = icon; self.match = match; self.filters = filters
    }
}
public enum CatalogScope: String, Codable, Sendable, CaseIterable { case all = "catalog", lists, groups, sections, tags, smartLists, templates }
public struct Catalog: Codable, Sendable, Equatable {
    public var lists: [ReminderList]
    public var groups: [NamedEntity]
    public var sections: [Section]
    public var tags: [Tag]
    public var smartLists: [SmartList]
    public var templates: [NamedEntity]
    public init(lists: [ReminderList] = [], groups: [NamedEntity] = [], sections: [Section] = [],
                tags: [Tag] = [], smartLists: [SmartList] = [], templates: [NamedEntity] = []) {
        self.lists = lists; self.groups = groups; self.sections = sections
        self.tags = tags; self.smartLists = smartLists; self.templates = templates
    }
}
