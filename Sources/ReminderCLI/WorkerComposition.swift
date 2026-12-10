import Foundation
import ReminderCore
import ReminderRuntime

struct WorkerComposition {
    var backend: () -> any ReminderBackend
    var diagnose: (Bool) -> Diagnostics
    var authorize: () throws -> Void
    var journalURL = DeletionJournal.defaultURL

    func execute(_ request: WorkerRequest, beforeMutation: @escaping () throws -> Void) -> WorkerResponse {
        switch request {
        case .doctor: return .diagnostics(diagnose(true))
        case .setup:
            var failure: Failure?
            do {
                try beforeMutation()
                try authorize()
            } catch { failure = error as? Failure ?? Failure(.outcomeUnknown, "Authorization result unavailable: \(error)") }
            var diagnostic = diagnose(false)
            diagnostic.error = failure
            return .diagnostics(diagnostic)
        case .operations(let commands, let display):
            var itemMutated = false, items: [OperationItemResult] = []
            let engineBackend = backend()
            let engine = Operations(backend: engineBackend, journalURL: journalURL) {
                itemMutated = true
                try beforeMutation()
            }
            for (index, command) in commands.enumerated() {
                itemMutated = false
                let item = OperationItemResult(index: index, execution: engine.execute(command), mutated: itemMutated)
                items.append(item)
                if item.status != .ok { break }
            }
            return .operations(items: items, totalCount: commands.count,
                               display: display ? Self.displayDirectory(for: items, backend: engineBackend) : nil)
        }
    }
}

enum BuildIdentity {
    static var version: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev" }
    static var current: String { (Bundle.main.object(forInfoDictionaryKey: "ReminderBuildID") as? String) ?? "reminder-dev-v1" }
    static var notes: [String] {
        ["Local acceptance is not proof of remote iCloud delivery.",
         "Private API support is macOS-version dependent; no live native behavior has been verified automatically.",
         "Ad-hoc rebuilds may lose TCC consent. Commands request access on first use (25s wait); setup waits longer; doctor never prompts."]
    }
    static var sandbox: String { SandboxState.current.rawValue }
}

extension WorkerComposition {
    /// Best-effort names for plain text; lookup failures never change a command's outcome.
    static func displayDirectory(for items: [OperationItemResult], backend: any ReminderBackend) -> DisplayDirectory? {
        var records: [Reminder] = [], resultLists: [ReminderList] = [], resultSections: [Section] = []
        var historyListIDs: [String] = []
        for item in items where item.status == .ok {
            switch item.result {
            case .reminders(let rows): records += rows
            case .mutation(let receipt): records += receipt.reminders; resultLists += receipt.lists
            case .catalog(let catalog, _): resultLists += catalog.lists; resultSections += catalog.sections
            case .deleted(let history): historyListIDs += history.entries.map(\.listID)
            default: break
            }
        }
        guard !records.isEmpty || !resultLists.isEmpty || !resultSections.isEmpty || !historyListIDs.isEmpty else { return nil }
        var directory = DisplayDirectory()
        func key(_ id: String) -> String { id.lowercased() }
        let lists = (try? backend.catalog([.lists]))?.lists ?? resultLists
        for list in lists {
            directory.lists[key(list.id)] = list.fields.name
            for member in list.members { directory.members[key(member.id)] = member.name }
        }
        if lists.contains(where: { $0.fields.groupID != nil }), let groups = try? backend.catalog([.groups]) {
            for group in groups.groups { directory.groups[key(group.id)] = group.name }
        }
        for record in records { directory.reminders[key(record.id)] = record.fields.title }
        for section in resultSections { directory.sections[key(section.id)] = section.name }
        var listIDs: [String] = [], seen = Set<String>()
        for listID in records.filter({ $0.fields.sectionID != nil }).map(\.fields.listID) + resultSections.map(\.listID) {
            if seen.insert(key(listID)).inserted { listIDs.append(listID) }
        }
        for listID in listIDs {
            guard let catalog = try? backend.catalog([.sections], listID: listID) else { continue }
            for section in catalog.sections where section.listID.caseInsensitiveCompare(listID) == .orderedSame {
                directory.sections[key(section.id)] = section.name
            }
        }
        return directory
    }
}
