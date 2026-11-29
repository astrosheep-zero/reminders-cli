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
        case .operations(let commands, let batch):
            var itemMutated = false, items: [BatchItemResult] = []
            let engine = Operations(backend: backend(), journalURL: journalURL) {
                itemMutated = true
                try beforeMutation()
            }
            for (index, command) in commands.enumerated() {
                itemMutated = false
                let execution = engine.execute(command)
                let item = BatchItemResult(index: index, execution: execution, mutated: itemMutated)
                items.append(item)
                if item.status != .ok { break }
            }
            return .operations(items: items, totalCount: commands.count, batchMode: batch)
        }
    }
}

enum BuildIdentity {
    static var version: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.4.0" }
    static var current: String { (Bundle.main.object(forInfoDictionaryKey: "ReminderBuildID") as? String) ?? "reminder-dev-v1" }
    static var notes: [String] {
        ["Local acceptance is not proof of remote iCloud delivery.",
         "Private API support is macOS-version dependent; no live native behavior has been verified automatically.",
         "Ad-hoc rebuilds may lose TCC consent. No permission prompts occur except explicit setup."]
    }
    static var sandbox: String { SandboxState.current.rawValue }
}
