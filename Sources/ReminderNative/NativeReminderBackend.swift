import Foundation
import ReminderKitShim
import ReminderCore

/// A single worker owns one backend. Public calls are serialized even if a caller
/// bypasses Operations; no private object or selector escapes ReminderKitShim.
public final class NativeReminderBackend: ReminderBackend {
    private let lock = NSRecursiveLock()
    private var bridge: RNBridge?
    private let openBridge: () throws -> RNBridge
    private let permission: () -> String
    private let preflight: ([String]) throws -> Void
    private let now: () -> ReminderDate
    private let requestAccess: (TimeInterval) throws -> Bool

    public convenience init() {
        self.init(openBridge: { try RNBridge.open() }, permission: Self.authorizationStatus)
    }
    init(openBridge: @escaping () throws -> RNBridge, permission: @escaping () -> String,
         preflight: @escaping ([String]) throws -> Void = NativeReminderBackend.checkFeatures,
         now: @escaping () -> ReminderDate = { ReminderDate.localNow() },
         requestAccess: @escaping (TimeInterval) throws -> Bool = NativeReminderBackend.requestAuthorization) {
        self.openBridge = openBridge
        self.permission = permission
        self.preflight = preflight
        self.now = now
        self.requestAccess = requestAccess
    }
    public static func authorizationStatus() -> String {
        switch RNAuthorizationStatus() {
        case 0: "notDetermined"
        case 1: "restricted"
        case 2: "denied"
        case 3: "fullAccess"
        case 4: "writeOnly"
        default: "unavailable"
        }
    }
    /// Any command's first use waits 25s for the dialog, safely inside the 30s
    /// worker deadline; setup waits 110s under its 120s deadline.
    public static let firstUsePromptTimeout: TimeInterval = 25
    public static let setupPromptTimeout: TimeInterval = 110
    public static let accessDeniedMessage = "Reminders full access is not granted. Ask the user to enable RemindersBridge in System Settings > Privacy & Security > Reminders, then retry."
    public static func requestAuthorization(timeout: TimeInterval = firstUsePromptTimeout) throws -> Bool {
        var error: NSError?
        let granted = RNRequestAuthorization(timeout, &error)
        if let error { throw failure(error) }
        return granted
    }
    /// Declaration of implementation scope, NOT a runtime probe or permission claim.
    public static func capabilities() -> [String] {
        ["implementation:ReminderKit-native", "liveVerification:priorSignedBuildOnly", "reminder:byID,find,create,sparseUpdate,complete,softDelete,restore",
         "catalog:lists,groups,sections,tags,customSmartLists,templates", "fields:dates,recurrence,alerts,location,vehicle,contact,url,images,joinedMemberAssignment",
         "smartFilters:tags,priorities,flagged,listsUnion,anyDate,civilDateRanges,oneDirectionRelativeDate,vehicle,noLocation",
         "listSort:manual,due,creation,priority,title,direction", "listPosition:writeOnlyDirective",
         "unsupported:arbitraryTimeFilters,coordinateFreePlaceFilters,overdueOnlyFilter,unknownFilterFamilyEdits,clearManualPosition,multipleURLs,multipleRecurrenceRules",
         "save:localAcceptanceOnly", "deleted:toolOnlyJournal", "permissions:promptOnFirstUse"]
    }
    private func serialized<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        do { return try body() } catch { throw Self.failure(error) }
    }
    private func store() throws -> RNBridge {
        if permission() == "notDetermined" { _ = try requestAccess(Self.firstUsePromptTimeout) }
        guard permission() == "fullAccess" else { throw Failure(.permission, Self.accessDeniedMessage) }
        if let bridge { return bridge }
        let opened = try openBridge(); bridge = opened; return opened
    }
    static func failure(_ error: Error) -> Failure {
        if let failure = error as? Failure { return failure }
        let native = error as NSError
        let code: ErrorCode
        if native.domain == RNErrorDomain {
            switch native.code {
            case 1: code = .unsupported; case 3: code = .notFound; case 4: code = .invalidInput
            case 5: code = .outcomeUnknown; case 6: code = .permission; default: code = .backend
            }
        } else { code = .backend }
        return Failure(code, native.localizedDescription, affectedIDs: native.userInfo["affectedIDs"] as? [String] ?? [])
    }
    private static func checkFeatures(_ features: [String]) throws {
        var error: NSError?
        guard RNPreflight(features, &error) else { throw Self.failure(error ?? NSError(domain: RNErrorDomain, code: 1)) }
    }
    public func checkSupport(for command: Command) throws {
        // Validate values first, then inspect command-specific Objective-C class
        // metadata. No store objects, prompts, requests or staged files are created.
        try serialized {
            var features: [String] = []
            switch command {
            case .create(let draft):
                features = try reminderFeatures("reminder.create", Translation.creationFields(draft.fields), images: draft.images)
            case .update(_, let patch):
                features = try reminderFeatures("reminder.update", Translation.patch(patch), images: patch.addImages)
            case .smartList(.create(let smart)):
                _ = try SmartFilters.data(smart.filters, match: smart.match); _ = try Translation.color(smart.color)
                features = ["smart.create", "smart.update", "appearance"]
            case .smartList(.update(_, let patch, let clear)):
                try patch.validate(clear: clear); _ = try Translation.color(patch.color)
                if !patch.filters.isEmpty { _ = try SmartFilters.data(patch.filters, match: patch.match ?? .all) }
                features = ["smart.update", "appearance"]
            case .list(.create(let fields)):
                _ = try Translation.listFields(fields); features = ["list.create", "list.update", "appearance"]
            case .list(.update(_, let patch, _)):
                _ = try Translation.color(patch.color); features = ["list.update", "appearance"]
            case .list(.delete): features = ["reminder.list", "list.delete"]
            case .list(.clearCompleted): features = ["reminder.list", "reminder.delete"]
            case .delete: features = ["reminder.delete"]
            case .restore: features = ["reminder.restore"]
            case .complete: features = ["reminder.update", "completed"]
            case .group(.create): features = ["group.create"]
            case .group(.rename): features = ["group.rename"]
            case .group(.delete): features = ["group.delete"]
            case .section(.create(_, _, let position)):
                features = position == nil ? ["section.create"] : ["section.create", "section.move"]
            case .section(.update(_, _, let patch)):
                // Core already validated the submitted patch; edge resolution can empty it.
                if patch.name != nil { features.append("section.rename") }
                if patch.position != nil { features.append("section.move") }
            case .section(.delete): features = ["section.delete"]
            case .smartList(.delete): features = ["smart.delete"]
            case .template(.create): features = ["template.create"]
            case .template(.use): features = ["template.use"]
            case .template(.delete): features = ["template.delete"]
            case .tag: features = ["tags.read", "tags", "reminder.update"]
            case .catalog(.all, _), .catalog(.tags, _): features = ["tags.read"]
            case .find(let query):
                features = [query.smartList == nil ? "reminder.find" : "smart.find"]
                if !(query.tags ?? []).isEmpty || !(query.excludeTags ?? []).isEmpty { features.append("tags.read") }
            case .show(_, _): break
            default: break
            }
            if !features.isEmpty { try preflight(features) }
            // Resolved account capability checks are reads before mutationStarted.
            // Initial unresolved names defer to Core's normalized second preflight.
            if case .restore(_, let list) = command, let list, UUID(uuidString: list) != nil {
                try store().validateRecovery(forList: list)
            }
            if case .smartList(.create) = command { try store().validateSmartListCreation() }
            switch command {
            case .tag(.rename(let name, _)), .tag(.delete(let name, _)): try store().validateTag(name)
            default: break
            }
        }
    }
    private func reminderFeatures(_ operation: String, _ fields: [String: Any], images: [ImageInput]) throws -> [String] {
        for image in images { _ = try ImageStaging.validate(image) }
        return [operation] + Array(fields.keys) + (images.isEmpty ? [] : ["addImages"])
    }
    private func rawReminder(_ id: String, concealed: Bool = false) throws -> [String: Any]? {
        try Translation.object(try store().reminder(id, concealed: concealed))
    }
    private func lookup(_ id: String) throws -> Reminder? {
        guard UUID(uuidString: id) != nil else { return nil } // Core then resolves an exact title.
        return try rawReminder(id).map(Translation.reminder)
    }
    private func requireReminder(_ id: String) throws -> Reminder {
        guard let reminder = try lookup(id) else { throw Failure(.notFound, "Reminder not found: \(id)") }
        return reminder
    }
    public func reminder(id: String) throws -> Reminder? { try serialized { try lookup(id) } }
    public func image(reminderID: String, imageID: String) throws -> ImageInput {
        try serialized {
            // The bridge reads only the requested attachment; sibling undownloaded
            // or oversized images cannot block this export.
            let image = try store().imageAttachment(imageID, onReminder: reminderID)
            return try ImageInput(fileName: Translation.value(image, "fileName"), contentType: Translation.value(image, "type"), bytes: Translation.value(image, "data"))
        }
    }
    public func restorableState(id: String) throws -> RestorableState {
        try serialized {
            if try rawReminder(id) != nil { return .active }
            return try rawReminder(id, concealed: true) == nil ? .absent : .restorable
        }
    }
    private func readReminders(listID: String? = nil, identifiers: [String]? = nil) throws -> [Reminder] {
        try store().reminders(inList: listID, identifiers: identifiers).map(Translation.reminder)
    }
    public func catalog(_ scopes: Set<CatalogScope>, listID: String? = nil) throws -> Catalog {
        try serialized {
            let native = try store(), scopes = scopes.contains(.all) ? Set(CatalogScope.allCases) : scopes
            let defaultID = scopes.contains(.lists) ? try native.defaultList() : ""
            return try Catalog(lists: scopes.contains(.lists) ? native.lists().map { try Translation.list($0, defaultID: defaultID) } : [],
                groups: scopes.contains(.groups) ? native.groups().map(named) : [],
                sections: scopes.contains(.sections) ? native.sections(inList: listID).map {
                    try Section(id: Translation.value($0, "id"), name: Translation.value($0, "name"), listID: Translation.value($0, "listID"), position: Translation.position($0["position"] as? [String: Any])) } : [],
                tags: scopes.contains(.tags) ? native.tagCounts().map { try Tag(name: Translation.value($0, "name"), openCount: Translation.value($0, "openCount"), totalCount: Translation.value($0, "totalCount")) } : [],
                smartLists: scopes.contains(.smartLists) ? native.smartLists().map(SmartFilters.decode) : [],
                templates: scopes.contains(.templates) ? native.templates().map(named) : [])
        }
    }
    private func named(_ raw: [String: Any]) throws -> NamedEntity {
        try NamedEntity(id: Translation.value(raw, "id"), name: Translation.value(raw, "name"),
            color: Translation.color(raw["color"] as? [String: Any]), icon: raw["icon"] as? String)
    }
    public func reminders(listID: String?) throws -> [Reminder] {
        try serialized { try preflight(["reminder.list"]); return try readReminders(listID: listID) }
    }
    public func reminders(matchingTitle title: String) throws -> [Reminder] {
        try serialized { try preflight(["reminder.title"]); return try store().reminders(matchingTitle: title).map(Translation.reminder) }
    }
    public func find(_ query: ReminderQuery) throws -> [Reminder] {
        try serialized {
            try Validation.query(query)
            if let smart = query.smartList {
                let ids = try store().contents(ofSmartList: smart, includeCompleted: query.includeCompleted)
                guard query.sort != nil else { return try readReminders(identifiers: Array(ids.dropFirst(query.offset).prefix(query.limit))) }
                let hydrated = try readReminders(identifiers: ids)
                return Array(Self.sortReminders(hydrated, by: query.sort, reverse: query.reverse)
                    .dropFirst(query.offset).prefix(query.limit))
            }
            var criteria: [[String: Any]] = []
            if let text = query.text {
                let matching: Int
                switch query.matching ?? .word { case .exact: matching = 0; case .prefix: matching = 1; case .word: matching = 2 }
                criteria.append(["base": "textualField", "arg0": text, "arg1": matching])
            }
            if let list = query.list {
                criteria.append(["base": "listID", "arg0": ["entityName": "REMList", "uuid": list], "arg1": ["includeForSiri": [:]]])
            }
            let hasDue = query.hasDueDate ?? (query.due != nil || query.dueFrom != nil || query.dueBefore != nil || query.today || query.overdue ? true : nil)
            for (name, value) in [("isCompleted", query.completed ?? (query.includeCompleted ? nil : false)),
                                  ("isFlagged", query.flagged), ("isUrgentForCurrentUser", query.urgent),
                                  ("isRecurrent", query.repeating), ("hasLocation", query.hasLocation), ("hasDueDate", hasDue)] {
                if let value { criteria.append(["base": name, "arg0": value]) }
            }
            let postFilter = needsPostFilter(query)
            let limit = postFilter ? Int(Int32.max) : query.limit
            let offset = postFilter ? 0 : query.offset
            func page(_ candidates: [Reminder]) -> [Reminder] {
                guard postFilter else { return candidates }
                let matches = candidates.filter { self.matchesPostFilter($0, query: query) }
                return Array(Self.sortReminders(matches, by: query.sort, reverse: query.reverse)
                    .dropFirst(query.offset).prefix(query.limit))
            }
            if !(query.tags ?? []).isEmpty || !(query.excludeTags ?? []).isEmpty {
                let ids = try store().reminderIDs(withIncludedTags: query.tags ?? [], excludedTags: query.excludeTags ?? [], matchAll: query.tagMatch != .any)
                guard !ids.isEmpty else { return [] }
                if criteria.isEmpty {
                    let selected = postFilter ? ids : Array(ids.dropFirst(offset).prefix(limit))
                    return try page(readReminders(identifiers: selected))
                }
                criteria.append(["base": "objectID", "arg0": ids.map { ["entityName": "REMReminder", "uuid": $0] }])
            }
            return try page(store().searchReminders(criteria: criteria, limit: limit, offset: offset).map(Translation.reminder))
        }
    }
    // REMSiriSearch has no verified exact priority, civil date, section, assignment or hierarchy predicates.
    private func needsPostFilter(_ query: ReminderQuery) -> Bool {
        query.priority != nil || query.due != nil || query.dueFrom != nil || query.dueBefore != nil
            || query.today || query.overdue
            || query.section != nil || query.hasSection != nil || !(query.assignees ?? []).isEmpty
            || query.hasAssignee != nil || query.parent != nil || query.hasParent != nil || query.hasChildren != nil
            || query.sort != nil
    }
    // Internal for deterministic clock-seam tests; only `find` calls it in production.
    func matchesPostFilter(_ item: Reminder, query: ReminderQuery) -> Bool {
        let fields = item.fields
        if let priority = query.priority, fields.priority != priority { return false }
        if case .date(let day) = query.due, fields.due?.day != day { return false }
        if let due = query.due, due.hasTime, fields.due != due { return false }
        if let from = query.dueFrom, !(fields.due.map { $0 >= from } ?? false) { return false }
        if let before = query.dueBefore, !(fields.due.map { $0 < before } ?? false) { return false }
        if query.today || query.overdue {
            guard let due = fields.due else { return false }
            let instant = now()
            if !(query.today && due.day == instant.day) && !(query.overdue && due.isOverdue(asOf: instant)) { return false }
        }
        if let section = query.section, !Self.same(fields.sectionID, section) { return false }
        if let hasSection = query.hasSection, (fields.sectionID != nil) != hasSection { return false }
        if let assignees = query.assignees, !assignees.isEmpty,
           !(fields.assigneeID.map { id in assignees.contains { Self.same($0, id) } } ?? false) { return false }
        if let hasAssignee = query.hasAssignee, (fields.assigneeID != nil) != hasAssignee { return false }
        if let parent = query.parent, !Self.same(fields.parentID, parent) { return false }
        if let hasParent = query.hasParent, (fields.parentID != nil) != hasParent { return false }
        if let hasChildren = query.hasChildren, (!item.childIDs.isEmpty) != hasChildren { return false }
        return true
    }
    /// Stable order with the original native order preserved on ties. Missing
    /// optional keys always sort after present keys, even when `reverse` is set.
    static func sortReminders(_ items: [Reminder], by sort: QuerySort?, reverse: Bool) -> [Reminder] {
        guard let sort else { return items }
        return items.enumerated().sorted { lhs, rhs in
            switch compare(lhs.element, rhs.element, by: sort, reverse: reverse) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }
    private static func compare(_ lhs: Reminder, _ rhs: Reminder, by sort: QuerySort, reverse: Bool) -> ComparisonResult {
        switch sort {
        case .due: return optional(lhs.fields.due, rhs.fields.due, ascending: !reverse, before: { $0 < $1 })
        case .start: return optional(lhs.fields.start, rhs.fields.start, ascending: !reverse, before: { $0 < $1 })
        case .creation: return optional(lhs.creationDate, rhs.creationDate, ascending: !reverse, before: { $0 < $1 })
        case .modified: return optional(lhs.lastModifiedDate, rhs.lastModifiedDate, ascending: reverse, before: { $0 < $1 })
        case .completed: return optional(lhs.completionDate, rhs.completionDate, ascending: reverse, before: { $0 < $1 })
        case .priority:
            let left = rank(lhs.fields.priority), right = rank(rhs.fields.priority)
            guard left != right else { return .orderedSame }
            let result: ComparisonResult = left > right ? .orderedAscending : .orderedDescending
            return reverse ? flipped(result) : result
        case .title:
            let result = lhs.fields.title.localizedStandardCompare(rhs.fields.title)
            return reverse ? flipped(result) : result
        }
    }
    /// `nil` keys sort after present keys regardless of direction.
    private static func optional<T>(_ lhs: T?, _ rhs: T?, ascending: Bool, before: (T, T) -> Bool) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending
        case (_, nil): return .orderedAscending
        case (let left?, let right?):
            if !before(left, right) && !before(right, left) { return .orderedSame }
            let result: ComparisonResult = before(left, right) ? .orderedAscending : .orderedDescending
            return ascending ? result : flipped(result)
        }
    }
    private static func flipped(_ result: ComparisonResult) -> ComparisonResult {
        switch result { case .orderedAscending: .orderedDescending; case .orderedDescending: .orderedAscending; case .orderedSame: .orderedSame }
    }
    private static func rank(_ priority: Priority) -> Int {
        switch priority { case .high: 3; case .medium: 2; case .low: 1; case .none: 0 }
    }
    private static func same(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) { case (nil, nil): true; case (.some(let a), .some(let b)): a.caseInsensitiveCompare(b) == .orderedSame; default: false }
    }
    /// Everything after a confirmed native save is uncertain if readback fails.
    /// A lost readback is never represented as a definite no-write error.
    private func readback<T>(ids: [String], _ body: () throws -> T) throws -> T {
        do { return try body() }
        catch {
            let cause = Self.failure(error)
            throw Failure(.outcomeUnknown, "Native save accepted locally, but confirmation failed: \(cause.message)", underlyingCode: cause.code, affectedIDs: ids)
        }
    }
    /// Shared save/receipt/attachment lifecycle for creates and sparse updates.
    /// Snapshot request-owned identities before any bridge read can reset them.
    private func saveReminder(changes: [String: Any], images: [ImageInput], existingIDs: Set<String> = [],
                              save: (RNBridge, [String: Any]) throws -> String,
                              confirm: ([Reminder], Set<String>) throws -> Void = { _, _ in }) throws -> MutationResult {
        let native = try store(), staging = images.isEmpty ? nil : try ImageStaging(images)
        var changes = changes; changes["addImages"] = staging?.images
        let id: String
        do { id = try save(native, changes) }
        catch {
            if Self.failure(error).code != .outcomeUnknown { try? staging?.release() }
            throw error
        }
        let receipt = Array(Set(native.lastSavedReminderIDs + [id])).sorted()
        let introduced = Set(native.lastIntroducedReminderIDs.map { $0.uppercased() })
        return try readback(ids: receipt) {
            let changed = try readReminders(identifiers: receipt)
            try confirm(changed, introduced)
            if let staging {
                guard let raw = try rawReminder(id) else { throw Failure(.backend, "Saved image owner disappeared") }
                try ImageStaging.verifyConsumed(images, nativeImages: Translation.value(raw, "images"), existingIDs: existingIDs, directory: staging.directory)
                try staging.release()
            }
            return MutationResult(affectedIDs: receipt, reminders: changed)
        }
    }
    public func createReminder(_ draft: ReminderDraft) throws -> MutationResult {
        try serialized {
            var changes = try Translation.creationFields(draft.fields)
            changes.removeValue(forKey: "listID") // Native creation already places it in this list.
            return try saveReminder(changes: changes, images: draft.images) { native, fields in
                try native.createReminder(inList: draft.fields.listID, title: draft.fields.title, changes: fields)
            }
        }
    }
    public func updateReminder(id: String, patch: ReminderPatch) throws -> MutationResult {
        try serialized {
            let old = try requireReminder(id), projected = try patch.applying(to: old.fields)
            return try saveReminder(changes: Translation.patch(patch), images: patch.addImages, existingIDs: Set(old.images.map(\.id)), save: { native, fields in
                try native.updateReminder(id, changes: fields); return id
            }, confirm: { changed, introduced in
                if !Self.same(old.fields.listID, projected.listID) && !old.childIDs.isEmpty {
                    guard let parent = changed.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }),
                          old.childIDs.allSatisfy({ child in parent.childIDs.contains { $0.caseInsensitiveCompare(child) == .orderedSame } }) else {
                        throw Failure(.backend, "Cross-list parent move did not preserve subtask relationships")
                    }
                    for childID in old.childIDs {
                        guard let child = changed.first(where: { $0.id.caseInsensitiveCompare(childID) == .orderedSame }),
                              Self.same(child.fields.listID, projected.listID), Self.same(child.fields.parentID, id) else {
                            throw Failure(.backend, "Cross-list parent move did not preserve subtask relationships")
                        }
                    }
                }
                if old.fields.recurrence != nil && !old.fields.completed && projected.completed {
                    // A continuing series introduces a request-owned completed clone; a
                    // finite series finishing its last occurrence completes in place.
                    let introducedCopy = changed.contains { $0.id.uppercased() != id.uppercased() && introduced.contains($0.id.uppercased())
                        && $0.fields.completed && $0.fields.recurrence == nil && $0.fields.title == projected.title }
                    let completedInPlace = changed.contains { $0.id.caseInsensitiveCompare(id) == .orderedSame && $0.fields.completed }
                    guard introducedCopy || completedInPlace else {
                        throw Failure(.backend, "Native recurrence save did not expose a request-owned completed-copy receipt")
                    }
                }
            })
        }
    }
    public func deleteReminders(ids: [String]) throws -> MutationResult {
        try serialized {
            try store().softDeleteReminders(ids)
            return try readback(ids: ids) {
                for id in ids {
                    guard try restorableState(id: id) == .restorable else { throw Failure(.backend, "Soft-deleted reminder not confirmed restorable: \(id)") }
                }
                return MutationResult(affectedIDs: ids)
            }
        }
    }
    public func restoreReminder(id: String, listID: String, knownChildIDs: [String], parentID: String?) throws -> MutationResult {
        try serialized {
            guard let root = try rawReminder(id, concealed: true) else { throw Failure(.notFound, "Restorable root not found") }
            let nativeParent = root["parentID"] as? String
            if let nativeParent, let parentID, !Self.same(nativeParent, parentID) {
                throw Failure(.conflict, "Deleted reminder's parent differs from journal evidence")
            }
            let expectedParent = parentID ?? nativeParent
            let nativeChildren: [String] = try Translation.value(root, "childIDs")
            let children = Set((knownChildIDs + nativeChildren).map { $0.uppercased() }).sorted()
            let ids = [id] + children
            let native = try store()
            try native.restoreReminders(ids, toList: listID, parentID: expectedParent)
            let receipt = Array(Set(ids + native.lastSavedReminderIDs)).sorted()
            return try readback(ids: receipt) {
                let reminders = try readReminders(identifiers: receipt)
                for reminder in reminders {
                    if expectedParent.map({ reminder.id.caseInsensitiveCompare($0) == .orderedSame }) == true {
                        guard Self.same(reminder.fields.listID, listID), reminder.fields.parentID == nil,
                              reminder.childIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else {
                            throw Failure(.backend, "Touched restore parent has inconsistent relationship readback")
                        }
                        continue
                    }
                    guard ids.contains(where: { $0.caseInsensitiveCompare(reminder.id) == .orderedSame }),
                          Self.same(reminder.fields.listID, listID),
                          Self.same(reminder.fields.parentID, Self.same(reminder.id, id) ? expectedParent : id) else {
                        throw Failure(.backend, "Restore readback has inconsistent list/parent links")
                    }
                }
                let restoredRoot = try requireReminder(id)
                guard Set(restoredRoot.childIDs.map { $0.uppercased() }) == Set(children) else {
                    throw Failure(.backend, "Restored root's children differ from journal evidence")
                }
                return MutationResult(affectedIDs: receipt, reminders: reminders)
            }
        }
    }
    private func listReceipt(_ id: String) throws -> MutationResult {
        let native = try store(), reminderIDs = native.lastSavedReminderIDs
        return try readback(ids: [id] + reminderIDs) {
            let defaultID = try native.defaultList()
            guard let raw = try native.lists().first(where: { ($0["id"] as? String)?.caseInsensitiveCompare(id) == .orderedSame }) else { throw Failure(.backend, "Saved list missing on readback") }
            return MutationResult(affectedIDs: [id] + reminderIDs, reminders: try readReminders(identifiers: reminderIDs), lists: [try Translation.list(raw, defaultID: defaultID)])
        }
    }
    public func createList(_ fields: ListFields) throws -> MutationResult {
        try serialized { try listReceipt(store().createList(fields.name, changes: Translation.listFields(fields))) }
    }
    public func updateList(id: String, fields: ListFields) throws -> MutationResult {
        try serialized { try store().updateList(id, changes: Translation.listFields(fields)); return try listReceipt(id) }
    }
    public func deleteList(id: String) throws -> MutationResult {
        try serialized {
            let affected = try readReminders(listID: id).map(\.id)
            try store().deleteList(id); return MutationResult(affectedIDs: [id] + affected)
        }
    }
    public func group(_ action: GroupAction) throws -> MutationResult {
        try serialized {
            let native = try store()
            switch action {
            case .create(let name): return MutationResult(affectedIDs: [try native.createGroup(name)])
            case .rename(let id, let name): try native.renameGroup(id, name: name); return MutationResult(affectedIDs: [id])
            case .delete(let id, let confirmed):
                guard confirmed else { throw Failure(.invalidInput, "Group deletion needs confirmation") }
                try native.deleteGroup(id); return MutationResult(affectedIDs: [id])
            }
        }
    }
    public func section(_ action: SectionAction) throws -> MutationResult {
        try serialized {
            try checkSupport(for: .section(action))
            let native = try store()
            switch action {
            case .create(let list, let name, let position):
                return MutationResult(affectedIDs: [try native.createSection(name, list: list, position: position.map(Translation.position))])
            case .update(let list, let id, let patch):
                var changes: [String: Any] = [:]
                if let name = patch.name { changes["name"] = name }
                if let position = patch.position { changes["position"] = Translation.position(position) }
                // An edge request that resolves to "already at the edge" carries no work.
                guard !changes.isEmpty else { return MutationResult(affectedIDs: [id]) }
                try native.updateSection(id, list: list, changes: changes); return MutationResult(affectedIDs: [id])
            case .delete(let list, let id, let confirmed):
                guard confirmed else { throw Failure(.invalidInput, "Section deletion needs confirmation") }
                try native.deleteSection(id, list: list); return MutationResult(affectedIDs: [id])
            }
        }
    }
    public func tag(_ action: TagAction) throws -> MutationResult {
        try serialized {
            let from: String, replacement: String?
            switch action {
            case .rename(let name, let new): from = name; replacement = new
            case .delete(let name, let confirmed):
                guard confirmed else { throw Failure(.invalidInput, "Tag deletion needs confirmation") }
                from = name; replacement = nil
            }
            let native = try store()
            let selected = try native.replaceTag(from, replacement: replacement)
            let affected = native.lastSavedReminderIDs
            return try readback(ids: Array(Set(selected + affected)).sorted()) {
                guard Set(selected.map { $0.uppercased() }) == Set(affected.map { $0.uppercased() }) else { throw Failure(.backend, "Native tag receipt does not cover the exact request-selected rows") }
                return MutationResult(affectedIDs: affected, reminders: try readReminders(identifiers: affected))
            }
        }
    }
    public func smartList(_ action: SmartListAction) throws -> MutationResult {
        try serialized {
            let native = try store()
            switch action {
            case .create(let smart):
                let fields: [String: Any] = ["filterData": try SmartFilters.data(smart.filters, match: smart.match),
                    "color": try Translation.color(smart.color) as Any? ?? NSNull(), "icon": smart.icon as Any? ?? NSNull()]
                return MutationResult(affectedIDs: [try native.createSmartList(smart.name, changes: fields)])
            case .update(let id, let patch, let clear):
                guard let raw = try native.smartLists().first(where: { Self.same($0["id"] as? String, id) }) else {
                    throw Failure(.notFound, "Smart list not found: \(id)")
                }
                let changes = try SmartFilters.changes(patch, clear: clear, current: SmartFilters.decode(raw))
                try native.updateSmartList(id, changes: changes)
                return MutationResult(affectedIDs: [id])
            case .delete(let id, let confirmed):
                guard confirmed else { throw Failure(.invalidInput, "Smart-list deletion needs confirmation") }
                try native.deleteSmartList(id); return MutationResult(affectedIDs: [id])
            }
        }
    }
    public func template(_ action: TemplateAction) throws -> MutationResult {
        try serialized {
            let native = try store()
            switch action {
            case .create(let name, let list, let completed): return MutationResult(affectedIDs: [try native.createTemplate(name, list: list, includeCompleted: completed)])
            case .use(let id, let name): return try listReceipt(native.useTemplate(id, name: name))
            case .delete(let id, let confirmed):
                guard confirmed else { throw Failure(.invalidInput, "Template deletion needs confirmation") }
                try native.deleteTemplate(id); return MutationResult(affectedIDs: [id])
            }
        }
    }
}
