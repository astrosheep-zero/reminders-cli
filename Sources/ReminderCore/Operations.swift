import Foundation

/// Serializes this engine instance; it is NOT a global or cross-device transaction.
/// Callbacks/backends must not re-enter execute. No automatic retry is ever performed.
public final class Operations: @unchecked Sendable {
    private let backend: any ReminderBackend
    private let journal: DeletionJournal
    private let onMutation: () throws -> Void
    private let lock = NSLock()
    private var started = false
    private var evidence: MutationResult?
    public init(backend: any ReminderBackend, journalURL: URL = DeletionJournal.defaultURL,
                onMutation: @escaping () throws -> Void = {}) {
        self.backend = backend; self.journal = DeletionJournal(url: journalURL); self.onMutation = onMutation
    }
    public func execute(_ command: Command) -> ExecutionResult {
        lock.lock(); defer { lock.unlock() }
        started = false; evidence = nil
        do {
            try validateInput(command)
            try backend.checkSupport(for: command)
            return ExecutionResult(status: .ok, result: try run(command))
        } catch {
            let failure = (error as? Failure) ?? Failure(.backend, String(describing: error))
            if started {
                let ids = Array(Set((evidence?.affectedIDs ?? []) + failure.affectedIDs)).sorted()
                return ExecutionResult(status: .unknown, result: evidence.map(OperationResult.mutation),
                    error: Failure(.outcomeUnknown, failure.message,
                                   underlyingCode: failure.underlyingCode ?? failure.code, affectedIDs: ids),
                    warnings: ["Mutation may have been accepted locally; do not automatically retry."])
            }
            return ExecutionResult(status: failure.code == .outcomeUnknown ? .unknown : .failed, error: failure)
        }
    }
    private func mutate(_ body: () throws -> MutationResult) throws -> MutationResult {
        try onMutation()
        started = true
        let result = try body()
        evidence = result
        return result
    }
    private func io<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let failure as Failure { throw failure }
        catch { throw Failure(.io, "Deletion journal: \(error)") }
    }
    private func run(_ command: Command) throws -> OperationResult {
        switch command {
        case .catalog(let scope, let list):
            let id = try list.map { try resolveList($0, backend.catalog([.lists])).id }
            return .catalog(try backend.catalog([scope], listID: id), scope: scope)
        case .find(var query):
            if let list = query.list { query.list = try resolveList(list, backend.catalog([.lists])).id }
            if let smart = query.smartList { query.smartList = try resolve(smart, backend.catalog([.smartLists]).smartLists, id: \.id, name: \.name).id }
            return .reminders(try backend.find(query))
        case .show(let reference): return .reminders([try reminder(reference)])
        case .image(let reference, let imageID):
            let item = try reminder(reference)
            guard let image = item.images.first(where: { same($0.id, imageID) }) else { throw Failure(.notFound, "Image not found") }
            return .image(try backend.image(reminderID: item.id, imageID: image.id))
        case .create(var draft):
            let catalog = try backend.catalog([.lists])
            if draft.fields.listID.isEmpty {
                if let parent = draft.fields.parentID { draft.fields.listID = try reminder(parent).fields.listID }
                else {
                    let defaults = catalog.lists.filter(\.isDefault)
                    guard defaults.count == 1 else { throw Failure(defaults.isEmpty ? .notFound : .ambiguous, "No unique default list") }
                    draft.fields.listID = defaults[0].id
                }
            }
            try resolveFields(&draft.fields, catalog: catalog)
            try Validation.fields(draft.fields, images: draft.images)
            try relationships(draft.fields, current: nil)
            // Recheck support with normalized values too (resolved list/account can affect capabilities).
            try backend.checkSupport(for: .create(draft))
            return .mutation(try mutate { try backend.createReminder(draft) })
        case .update(let reference, let version, let patch):
            let current = try reminder(reference)
            try check(current, version)
            var projected = try patch.applying(to: current.fields)
            try resolveFields(&projected, catalog: backend.catalog([.lists]))
            try Validation.fields(projected, images: patch.addImages)
            var resolved = patch
            resolved.removeImageIDs = try patch.removeImageIDs.map { id in
                guard let image = current.images.first(where: { same($0.id, id) }) else { throw Failure(.notFound, "Image to remove not found") }
                return image.id
            }
            try relationships(projected, current: current)
            if case .set = patch.listID { resolved.listID = .set(projected.listID) }
            if case .set = patch.parentID, let id = projected.parentID { resolved.parentID = .set(id) }
            if case .set = patch.sectionID, let id = projected.sectionID { resolved.sectionID = .set(id) }
            if case .set = patch.assigneeID, let id = projected.assigneeID { resolved.assigneeID = .set(id) }
            if case .set = patch.position, let position = projected.position { resolved.position = .set(position) }
            try backend.checkSupport(for: .update(id: current.id, version: version, patch: resolved))
            // Still an optimistic read/check/save, not atomic compare-and-swap.
            try recheck(current)
            return .mutation(try mutate { try backend.updateReminder(id: current.id, patch: resolved) })
        case .complete(let reference, let version, let completed):
            var patch = ReminderPatch(); patch.completed = .set(completed)
            return try run(.update(id: reference, version: version, patch: patch))
        case .delete(let reference, let version):
            let root = try reminder(reference); try check(root, version)
            try backend.checkSupport(for: .delete(id: root.id, version: version))
            let records = try deletionTree(root)
            return .mutation(try deleting(records) { try backend.deleteReminders(ids: records.map(\.id)) })
        case .deleted: return try deleted()
        case .restore(let reference, let target): return .mutation(try restore(reference, target: target))
        case .list(let action): return .mutation(try list(action))
        case .group(let action): return .mutation(try group(action))
        case .section(let action): return .mutation(try section(action))
        case .tag(let action): return .mutation(try mutate { try backend.tag(action) })
        case .smartList(let action): return .mutation(try smartList(action))
        case .template(let action): return .mutation(try template(action))
        }
    }
    private func same(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == rhs }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
    private func resolve<T>(_ input: String, _ candidates: [T], id: (T) -> String, name: (T) -> String) throws -> T {
        let ids = candidates.filter { same(id($0), input) }
        let matches = ids.isEmpty ? candidates.filter { name($0) == input } : ids
        guard matches.count == 1 else { throw Failure(matches.isEmpty ? .notFound : .ambiguous, "No unique match for \(input)") }
        return matches[0]
    }
    private func resolveList(_ input: String, _ catalog: Catalog) throws -> ReminderList { try resolve(input, catalog.lists, id: \.id, name: \.fields.name) }
    private func reminder(_ input: String) throws -> Reminder {
        // Backend guarantees case-insensitive ID lookup. No whole-account scan is imposed for IDs.
        if let item = try backend.reminder(id: input) { return item }
        if UUID(uuidString: input) != nil { throw Failure(.notFound, "Reminder not found: \(input)") }
        let matches = try backend.reminders(matchingTitle: input)
        guard matches.count == 1 else { throw Failure(matches.isEmpty ? .notFound : .ambiguous, "No unique reminder named \(input)") }
        return matches[0]
    }
    private func byID(_ id: String) throws -> Reminder {
        guard let item = try backend.reminder(id: id) else { throw Failure(.notFound, "Reminder not found: \(id)") }
        return item
    }
    private func check(_ item: Reminder, _ version: String?) throws {
        if let version, try item.version() != version { throw Failure(.conflict, "Reminder changed: \(item.id)") }
    }
    private func recheck(_ item: Reminder) throws { try check(byID(item.id), item.version()) }
    private func resolveFields(_ fields: inout ReminderFields, catalog: Catalog) throws {
        let list = try resolveList(fields.listID, catalog); fields.listID = list.id
        if let parent = fields.parentID { fields.parentID = try reminder(parent).id }
        if let section = fields.sectionID {
            fields.sectionID = try resolve(section, backend.catalog([.sections], listID: list.id).sections, id: \.id, name: \.name).id
        }
        if let position = fields.position { fields.position = try position.relative(to: reminder(position.neighborID).id) }
        if let member = fields.assigneeID {
            let candidates = member == "me" ? list.members.filter(\.isCurrentUser) : list.members
            fields.assigneeID = try resolve(member == "me" && candidates.count == 1 ? candidates[0].id : member,
                                            candidates, id: \.id, name: \.name).id
        }
    }
    private func relationships(_ fields: ReminderFields, current: Reminder?) throws {
        if let current, !same(current.fields.listID, fields.listID), !current.childIDs.isEmpty {
            throw Failure(.invalidInput, "Cannot move a parent with children")
        }
        try validateParent(id: current?.id, parentID: fields.parentID, listID: fields.listID,
                           hasChildren: !(current?.childIDs.isEmpty ?? true))
        if let position = fields.position {
            let neighbor = try byID(position.neighborID)
            guard current.map({ !same($0.id, neighbor.id) }) ?? true,
                  same(neighbor.fields.listID, fields.listID), same(neighbor.fields.sectionID, fields.sectionID),
                  same(neighbor.fields.parentID, fields.parentID) else {
                throw Failure(.invalidInput, "Order neighbor must be distinct and in the same list, section and parent")
            }
        }
    }
    /// Matching a saved parent ID alone is not relationship verification: read the active parent.
    private func validateParent(id: String?, parentID: String?, listID: String, hasChildren: Bool) throws {
        guard let parentID else { return }
        guard id.map({ !same($0, parentID) }) ?? true else { throw Failure(.invalidInput, "Cannot parent a reminder to itself") }
        let parent = try byID(parentID)
        guard parent.fields.parentID == nil, same(parent.fields.listID, listID), !hasChildren else {
            throw Failure(.invalidInput, "Parent must be top-level in the same list; nesting is limited to one level")
        }
    }
    private func deletionTree(_ root: Reminder) throws -> [Reminder] {
        var records = [root]
        for id in root.childIDs {
            let child = try byID(id)
            guard same(child.fields.parentID, root.id), same(child.fields.listID, root.fields.listID), child.childIDs.isEmpty else {
                throw Failure(.conflict, "Child relationships changed")
            }
            records.append(child)
        }
        guard Set(records.map { $0.id.lowercased() }).count == records.count else { throw Failure(.conflict, "Duplicate deletion IDs") }
        return records
    }
    private func deleting(_ records: [Reminder], additionalReceiptIDs: [String]? = nil, body: () throws -> MutationResult) throws -> MutationResult {
        let now = Date()
        let recordIDs = Set(records.map { $0.id.lowercased() })
        try io { try journal.transaction { entries in
            entries.removeAll { recordIDs.contains($0.id.lowercased()) }
            for item in records {
                entries.append(DeletionEntry(id: item.id, title: item.fields.title, listID: item.fields.listID,
                                            parentID: item.fields.parentID, time: now, state: .pending))
            }
        } }
        // The journal is intentionally retained even if this last optimistic check fails.
        for item in records { try recheck(item) }
        let result = try mutate(body)
        if let additionalReceiptIDs {
            let allowed = recordIDs.union(additionalReceiptIDs.map { $0.lowercased() })
            guard result.affectedIDs.allSatisfy({ allowed.contains($0.lowercased()) }) else {
                throw Failure(.conflict, "List deletion receipt includes reminders outside the journaled snapshot")
            }
        }
        try io { try journal.transaction { entries in
            for index in entries.indices where recordIDs.contains(entries[index].id.lowercased()) {
                // A newer process's deletion intent must not be overwritten by an older completion.
                if entries[index].time == now { entries[index].state = .confirmed }
            }
        } }
        return result
    }
    private func deleted() throws -> OperationResult {
        let snapshot = try io { try journal.read() }
        let byID = Dictionary(grouping: snapshot, by: { $0.id.lowercased() })
        let states = try byID.mapValues { try backend.restorableState(id: $0[0].id) }
        let entries = try io { try journal.transaction { entries in
            entries = entries.compactMap { original in
                // Never reconcile a concurrent change or a failed by-ID read.
                guard snapshot.contains(original), let state = states[original.id.lowercased()] else { return original }
                if state == .restorable {
                    var confirmed = original
                    confirmed.state = .confirmed
                    return confirmed
                }
                // Active pending means interrupted before deletion; keep intent visible.
                return state == .active && original.state == .pending ? original : nil
            }
            return entries.sorted { $0.time > $1.time }
        } }
        return .deleted(DeletedResult(entries: entries))
    }
    private func restore(_ reference: String, target: String?) throws -> MutationResult {
        let entries = try io { try journal.read() }
        let candidates = entries.filter { same($0.id, reference) || $0.title == reference }
        let entry = candidates.isEmpty ? nil : try resolve(reference, candidates, id: \.id, name: \.title)
        let id = entry?.id ?? reference
        guard let list = target ?? entry?.listID else { throw Failure(.invalidInput, "Restore requires saved original list or explicit target") }
        let listID = try resolveList(list, backend.catalog([.lists])).id
        guard try backend.restorableState(id: id) == .restorable else { throw Failure(.notFound, "Reminder is not restorable") }
        let expected = entries.filter { same($0.id, id) || same($0.parentID, id) }.map(\.id)
        let children = expected.filter { !same($0, id) }
        // A saved child can only rejoin an active top-level parent in the target list.
        // Restoring a whole root+children tree instead validates internal parents after native restore.
        try validateParent(id: id, parentID: entry?.parentID, listID: listID,
                           hasChildren: !children.isEmpty)
        try backend.checkSupport(for: .restore(id: id, list: listID))
        var mutation = try mutate { try backend.restoreReminder(id: id, listID: listID, knownChildIDs: children, parentID: entry?.parentID) }
        let ids = Array(Set([id] + expected + mutation.affectedIDs)).sorted()
        mutation.affectedIDs = ids; evidence = mutation
        let idKeys = Set(ids.map { $0.lowercased() })
        // Keep every snapshot record per ID: confirmation may only remove an exact
        // saved entry, never a concurrent process's newer deletion intent.
        let savedByID = Dictionary(grouping: entries, by: { $0.id.lowercased() })
        let savedParents = Set(entries.filter { idKeys.contains($0.id.lowercased()) }.compactMap { $0.parentID?.lowercased() })
        // A restored subtask can also change its already-active parent. That
        // parent is auxiliary evidence, not another restored/deleted child.
        let restoredRoot = try byID(id)
        let auxiliaryParentID = restoredRoot.fields.parentID
        // Journal membership is evidence of a past delete, not proof that an
        // arbitrary receipt ID belongs to this restored tree. Establish actual
        // subtree membership from the restored root before consulting entries.
        let childKeys = Set(restoredRoot.childIDs.map { $0.lowercased() })
        let restoredTreeKeys = childKeys.union([id.lowercased()])
        guard childKeys.isSubset(of: idKeys) else {
            throw Failure(.conflict, "Restore receipt omitted an actual child")
        }
        var restored: [Reminder] = []
        // Publish partial evidence on failure without copying the growing array on every iteration.
        defer {
            if !restored.isEmpty { mutation.reminders = restored; evidence = mutation }
        }
        for affectedID in ids {
            // Do not compactMap: a missing child or a failed read invalidates confirmation.
            let item = try byID(affectedID)
            guard same(item.fields.listID, listID) else { throw Failure(.conflict, "Restored reminder is in unexpected list") }
            if same(auxiliaryParentID, affectedID) {
                guard !same(affectedID, id), item.fields.parentID == nil, item.childIDs.contains(where: { same($0, id) }) else {
                    throw Failure(.conflict, "Auxiliary restore parent is not the active top-level parent of the restored root")
                }
            } else {
                let key = affectedID.lowercased()
                guard same(affectedID, id) || (childKeys.contains(key) && same(item.fields.parentID, id)) else {
                    throw Failure(.conflict, "Restore receipt contains an unrelated record")
                }
                if let saved = savedByID[key]?.first, !same(item.fields.parentID, saved.parentID) {
                    throw Failure(.conflict, "Restored reminder has unexpected parent")
                }
                try validateParent(id: item.id, parentID: item.fields.parentID, listID: item.fields.listID,
                                   hasChildren: !item.childIDs.isEmpty || savedParents.contains(item.id.lowercased()))
            }
            restored.append(item)
        }
        mutation.reminders = restored; evidence = mutation
        try io { try journal.transaction { current in
            current.removeAll { candidate in
                restoredTreeKeys.contains(candidate.id.lowercased()) && savedByID[candidate.id.lowercased()]?.contains(candidate) == true
            }
        } }
        return mutation
    }
    private func list(_ input: ListAction) throws -> MutationResult {
        let catalog = try backend.catalog([.lists])
        func resolved(_ original: ListFields, currentID: String? = nil) throws -> ListFields {
            var f = original; try Validation.list(f)
            if let group = f.groupID { f.groupID = try resolve(group, backend.catalog([.groups]).groups, id: \.id, name: \.name).id }
            if let position = f.position {
                let neighbor = try resolveList(position.neighborID, catalog)
                guard neighbor.id != currentID, neighbor.fields.groupID == f.groupID else { throw Failure(.invalidInput, "Invalid list order neighbor") }
                f.position = position.relative(to: neighbor.id)
            }
            return f
        }
        switch input {
        case .create(let f):
            let fields = try resolved(f)
            return try mutate { try backend.createList(fields) }
        case .update(let name, let patch, let clear):
            let current = try resolveList(name, catalog), f = try resolved(patch.applying(to: current.fields, clear: clear), currentID: current.id)
            return try mutate { try backend.updateList(id: current.id, fields: f) }
        case .delete(let name, _), .clearCompleted(let name, _):
            let id = try resolveList(name, catalog).id
            let all = try backend.reminders(listID: id)
            let isDelete: Bool; if case .delete = input { isDelete = true } else { isDelete = false }
            var selected = all.filter { isDelete || $0.fields.completed }
            var selectedIDs = Set(selected.map { $0.id.lowercased() })
            // Native parent deletion also deletes children, including incomplete children.
            for item in selected {
                for child in try deletionTree(item).dropFirst() {
                    if selectedIDs.insert(child.id.lowercased()).inserted { selected.append(child) }
                }
            }
            if isDelete { return try deleting(selected, additionalReceiptIDs: [id]) { try backend.deleteList(id: id) } }
            guard !selected.isEmpty else { return MutationResult(affectedIDs: []) }
            // Delete the exact journaled snapshot, not a second native selection that could grow.
            return try deleting(selected) { try backend.deleteReminders(ids: selected.map(\.id)) }
        }
    }
    private func group(_ input: GroupAction) throws -> MutationResult {
        let catalog = try backend.catalog([.groups, .lists]); let action: GroupAction
        switch input {
        case .create: action = input
        case .rename(let group, let name): action = .rename(try resolve(group, catalog.groups, id: \.id, name: \.name).id, name: name)
        case .delete(let group, _):
            let id = try resolve(group, catalog.groups, id: \.id, name: \.name).id
            guard !catalog.lists.contains(where: { same($0.fields.groupID, id) }) else {
                throw Failure(.invalidInput, "Group is not empty")
            }
            action = .delete(id, confirmed: true)
        }
        return try mutate { try backend.group(action) }
    }
    private func section(_ input: SectionAction) throws -> MutationResult {
        let list: String
        switch input {
        case .create(let value, _, _), .update(let value, _, _), .delete(let value, _, _): list = value
        }
        let id = try resolveList(list, backend.catalog([.lists])).id
        let candidates: [Section] = if case .create(_, _, nil) = input { [] }
            else { try backend.catalog([.sections], listID: id).sections.filter { same($0.listID, id) } }
        func sectionID(_ reference: String) throws -> String { try resolve(reference, candidates, id: \.id, name: \.name).id }
        func ordered(_ position: Position, excluding section: String? = nil) throws -> Position {
            let neighbor = try sectionID(position.neighborID)
            guard !same(section, neighbor) else { throw Failure(.invalidInput, "Cannot order section against itself") }
            return position.relative(to: neighbor)
        }
        let action: SectionAction
        switch input {
        case .create(_, let name, let position):
            action = .create(list: id, name: name, position: try position.map { try ordered($0) })
        case .update(_, let section, var patch):
            let section = try sectionID(section)
            patch.position = try patch.position.map { try ordered($0, excluding: section) }
            action = .update(list: id, section: section, patch: patch)
        case .delete(_, let section, _): action = .delete(list: id, section: try sectionID(section), confirmed: true)
        }
        return try mutate { try backend.section(action) }
    }
    private func smartList(_ input: SmartListAction) throws -> MutationResult {
        let scopes: Set<CatalogScope>
        switch input { case .create: scopes = [.lists]; case .update: scopes = [.lists, .smartLists]; case .delete: scopes = [.smartLists] }
        let catalog = try backend.catalog(scopes); let action: SmartListAction
        func filters(_ submitted: [SmartFilter]) throws -> [SmartFilter] {
            try submitted.map { filter in
                if case .lists(let lists) = filter { return .lists(try lists.map { try resolveList($0, catalog).id }) }
                return filter
            }
        }
        switch input {
        case .create(var draft):
            draft.filters = try filters(draft.filters); action = .create(draft)
        case .update(let name, var patch, let clear):
            let current = try resolve(name, catalog.smartLists, id: \.id, name: \.name)
            patch.filters = try filters(patch.filters)
            _ = try patch.applying(to: current, clear: clear)
            action = .update(current.id, patch, clear: clear)
        case .delete(let name, _): action = .delete(try resolve(name, catalog.smartLists, id: \.id, name: \.name).id, confirmed: true)
        }
        try backend.checkSupport(for: .smartList(action))
        return try mutate { try backend.smartList(action) }
    }
    private func template(_ input: TemplateAction) throws -> MutationResult {
        let scopes: Set<CatalogScope> = if case .create = input { [.lists] } else { [.templates] }
        let catalog = try backend.catalog(scopes); let action: TemplateAction
        switch input {
        case .create(let name, let list, let include): action = .create(name: name, list: try resolveList(list, catalog).id, includeCompleted: include)
        case .use(let template, let name): action = .use(try resolve(template, catalog.templates, id: \.id, name: \.name).id, newListName: name)
        case .delete(let template, _): action = .delete(try resolve(template, catalog.templates, id: \.id, name: \.name).id, confirmed: true)
        }
        return try mutate { try backend.template(action) }
    }
    private func validateInput(_ command: Command) throws {
        switch command {
        case .catalog(let scope, let list):
            guard list == nil || scope == .sections else { throw Failure(.invalidInput, "List filter requires sections scope") }
        case .find(let query): try Validation.query(query)
        case .create(let draft): try Validation.fields(draft.fields, images: draft.images, listRequired: false)
        case .update(_, let version, _), .complete(_, let version, _), .delete(_, let version):
            guard version != "" else { throw Failure(.invalidInput, "Expected version must not be empty") }
        case .list(.create(let fields)): try Validation.list(fields)
        case .list(.update(_, let patch, let clear)): try patch.validate(clear: clear)
        case .group(.create(let name)), .group(.rename(_, let name)), .template(.create(let name, _, _)), .template(.use(_, .some(let name))):
            try Validation.name(name)
        case .section(.create(_, let name, let position)):
            try Validation.name(name)
            if let position { try Validation.name(position.neighborID) }
        case .section(.update(_, _, let patch)): try patch.validate()
        case .tag(.rename(_, let name)): try Validation.tags([name])
        case .smartList(.create(let draft)):
            try Validation.appearance(name: draft.name, color: draft.color, icon: draft.icon)
            try Validation.filters(draft.filters)
        case .smartList(.update(_, let patch, let clear)): try patch.validate(clear: clear)
        case .list(.delete(_, let yes)), .list(.clearCompleted(_, let yes)), .group(.delete(_, let yes)),
             .section(.delete(_, _, let yes)), .tag(.delete(_, let yes)), .smartList(.delete(_, let yes)), .template(.delete(_, let yes)):
            guard yes else { throw Failure(.invalidInput, "Explicit confirmation required") }
        case .show, .restore, .deleted, .image, .template(.use(_, nil)): break
        }
    }
}
