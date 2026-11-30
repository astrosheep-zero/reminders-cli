import Testing
import Foundation
import ReminderCore
import ReminderRuntime
@testable import ReminderCLI

private final class FixtureBackend: ReminderBackend {
    var items = ["A": Reminder(id: "A", fields: ReminderFields(title: "A", listID: "fixture-list"))]
    var calls: [String] = []
    var saves: [String] = []
    var failSave: String?
    var removed: [String: Reminder] = [:]
    func checkSupport(for command: Command) throws {}
    func catalog(_ scopes: Set<CatalogScope>, listID: String?) throws -> Catalog {
        Catalog(lists: [ReminderList(id: "fixture-list", fields: ListFields(name: "Inbox"), isDefault: true),
                        ReminderList(id: "fixture-list-2", fields: ListFields(name: "Work"))])
    }
    func reminder(id: String) throws -> Reminder? { calls.append(id); return items[id] }
    func reminders(matchingTitle: String) throws -> [Reminder] { items.values.filter { $0.fields.title == matchingTitle } }
    func createReminder(_ draft: ReminderDraft) throws -> MutationResult {
        let id = draft.fields.title
        items[id] = Reminder(id: id, fields: draft.fields)
        return try saved([id])
    }
    func updateReminder(id: String, patch: ReminderPatch) throws -> MutationResult {
        let old = items[id]!.fields
        items[id]!.fields = try patch.applying(to: old)
        var moved = [id]
        let listID = items[id]!.fields.listID
        if listID.caseInsensitiveCompare(old.listID) != .orderedSame {
            for child in items[id]!.childIDs {
                items[child]?.fields.listID = listID
                moved.append(child)
            }
        }
        return try saved(moved)
    }
    private func saved(_ ids: [String]) throws -> MutationResult {
        saves.append(contentsOf: ids)
        if let failSave, ids.contains(failSave) { throw Failure(.backend, "Save acknowledgement lost", affectedIDs: ids) }
        return MutationResult(affectedIDs: ids, reminders: ids.compactMap { items[$0] })
    }
    func restorableState(id: String) throws -> RestorableState { removed[id] == nil ? .active : .restorable }
    func deleteReminders(ids: [String]) throws -> MutationResult {
        for id in ids { removed[id] = items.removeValue(forKey: id) }
        return MutationResult(affectedIDs: ids)
    }
    func restoreReminder(id: String, listID: String, knownChildIDs: [String], parentID: String?) throws -> MutationResult {
        items[id] = removed.removeValue(forKey: id)
        return try saved([id])
    }
}

struct CompositionTests {
    private func composition(_ backend: FixtureBackend) -> WorkerComposition {
        WorkerComposition(backend: { backend }, diagnose: { _ in
            Diagnostics(authorization: "notDetermined", sandbox: "notSandboxed", buildID: "fixture", capabilities: [], notes: [])
        }, authorize: { throw Failure(.permission, "Fixture denied") })
    }
    private func request(_ args: [String]) throws -> WorkerRequest {
        guard case .worker(let request) = try CLIParser.parse(args).request else { throw invalid("Expected worker request") }
        return try JSONDecoder().decode(WorkerRequest.self, from: JSONEncoder().encode(request))
    }
    private func transport(_ response: WorkerResponse, _ request: WorkerRequest, marked: Bool) throws -> OutputEnvelope {
        Presentation.transport(.result(try JSONEncoder().encode(response)), request: request, sawMutation: marked)
    }
    @Test func homogeneousCommandsUseOneBackendAndMergeReceipts() throws {
        let backend = FixtureBackend()
        var worker = composition(backend), constructions = 0, markers = 0
        worker.backend = { constructions += 1; return backend }
        let add = try request(["add", "B", "C", "--due=2030-01-02T12:34"])
        let output = try transport(worker.execute(add) { markers += 1 }, add, marked: true)
        #expect(constructions == 1 && markers == 2)
        #expect(output.exitStatus == 0)
        #expect(output.result?.mutation?.affectedIDs == ["B", "C"])
        #expect(output.result?.mutation?.count == 2)
        let show = try request(["show", "C", "B"])
        let shown = try transport(worker.execute(show) { Issue.record("show must not mark") }, show, marked: false)
        #expect(shown.result?.reminders?.map(\.reminder.id) == ["C", "B"])
        let version = try #require(try backend.items["C"]?.version())
        #expect(String(decoding: try shown.json(), as: UTF8.self).contains("\"version\":\"\(version)\""))
    }
    @Test func partialStopKeepsDefiniteFailureAfterEarlierSave() throws {
        let backend = FixtureBackend()
        let worker = composition(backend)
        let done = try request(["done", "A", "missing", "never"])
        var markers = 0
        let response = worker.execute(done) { markers += 1 }
        let output = try transport(response, done, marked: true)
        #expect(markers == 1 && backend.saves == ["A"] && !backend.calls.contains("never"))
        #expect(output.status == .failed && output.exitStatus == 2)
        #expect(output.error?.affectedIDs == ["A"])
        #expect(output.warnings.contains("1 item(s) committed before stopping."))
    }
    @Test func batchStopsOnUnknownAndReportsBothReceipts() throws {
        let backend = FixtureBackend()
        backend.failSave = "B"
        let worker = composition(backend)
        let commands = try CLIParser.batchCommands(Data(#"[{"op":"done","id":"A"},{"op":"show","id":"A"},{"op":"add","title":"B"},{"op":"add","title":"C"}]"#.utf8))
        let request = WorkerRequest.operations(commands, batchMode: true, display: true)
        let output = try transport(worker.execute(request) {}, request, marked: true)
        #expect(output.exitStatus == 5 && output.status == .unknown)
        #expect(backend.saves == ["A", "B"])
        #expect(output.error?.affectedIDs == ["A", "B"])
        let body = try #require(output.result)
        #expect(body.kind == .batch && body.completedCount == 2 && body.totalCount == 4)
        #expect(body.items?.map(\.status) == [.ok, .ok, .unknown])
        #expect(body.items?.map(\.mutated) == [true, false, true])
        #expect(body.items?[1].result?.reminders?.first?.reminder.fields.completed == true)
        #expect(body.items?[2].error?.underlyingCode == .backend)
    }
    @Test func markerErrorCannotBecomeDefiniteFailure() throws {
        let backend = FixtureBackend()
        let done = try request(["done", "A"])
        let answer = composition(backend).execute(done) { throw Failure(.io, "Marker write failed") }
        let output = try transport(answer, done, marked: true)
        #expect(backend.saves.isEmpty)
        #expect(output.status == .unknown && output.error?.underlyingCode == .io)
    }
    @Test func staleVersionDoesNotSaveAndMalformedAnswersFailClosed() throws {
        let backend = FixtureBackend()
        let done = try request(["done", "A", "--expect-version=stale"])
        let failed = composition(backend).execute(done) { Issue.record("Stale version must not mark") }
        #expect(try transport(failed, done, marked: false).error?.code == .conflict)
        #expect(backend.saves.isEmpty)
        #expect(try transport(failed, done, marked: true).exitStatus == 5)
        let wrongKind = WorkerResponse.operations(items: [.init(index: 0, execution: .init(status: .ok, result: .catalog(Catalog())), mutated: true)], totalCount: 1, batchMode: false, display: nil)
        #expect(try transport(wrongKind, done, marked: true).exitStatus == 5)
        #expect(Presentation.transport(.result(Data("garbled".utf8)), request: done, sawMutation: true).exitStatus == 5)
        #expect(Presentation.transport(.result(Data("garbled".utf8)), request: done, sawMutation: false).exitStatus == 6)
    }
    @Test func deleteAndRestoreRoundTripThroughRealJournal() throws {
        let backend = FixtureBackend()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cli-crud-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var worker = composition(backend)
        worker.journalURL = directory.appendingPathComponent("deleted.json")
        let delete = try request(["delete", "A"])
        #expect(try transport(worker.execute(delete) {}, delete, marked: true).exitStatus == 0)
        let history = try request(["deleted"])
        let output = try transport(worker.execute(history) { Issue.record("History must not mark a native save") }, history, marked: false)
        #expect(output.result?.scope == .toolOnly && output.result?.entries?.first?.state == .confirmed)
        let restore = try request(["restore", "A"])
        #expect(try transport(worker.execute(restore) {}, restore, marked: true).exitStatus == 0)
        #expect(backend.items["A"] != nil)
        #expect(try DeletionJournal(url: worker.journalURL).read().isEmpty)
    }
    @Test func crossListParentMoveSavesTheSubtreeOnce() throws {
        let backend = FixtureBackend()
        backend.items["P"] = Reminder(id: "P", fields: ReminderFields(title: "P", listID: "fixture-list"), childIDs: ["C"])
        backend.items["C"] = Reminder(id: "C", fields: ReminderFields(title: "C", listID: "fixture-list", parentID: "P"))
        let edit = try request(["edit", "P", "--list=Work"])
        let output = try transport(composition(backend).execute(edit) {}, edit, marked: true)
        #expect(output.exitStatus == 0)
        #expect(backend.saves == ["P", "C"])
        #expect(backend.items["P"]?.fields.listID == "fixture-list-2")
        #expect(backend.items["C"]?.fields.listID == "fixture-list-2")
        #expect(output.result?.mutation?.affectedIDs == ["P", "C"])
    }
    @Test func doctorAndSetupDoNotOpenWorkerBackend() throws {
        var worker = composition(FixtureBackend())
        worker.backend = { Issue.record("Diagnostics must not open the operation backend"); return FixtureBackend() }
        let doctor = worker.execute(.doctor) { Issue.record("doctor must not mark") }
        #expect(try transport(doctor, .doctor, marked: false).status == .ok)
        var marked = false
        let setup = worker.execute(.setup) { marked = true }
        #expect(marked)
        #expect(try transport(setup, .setup, marked: true).exitStatus == 3)
    }

    @Test func plainTextCarriesDisplayNamesWhilePlusJSONOmitsThem() throws {
        let backend = FixtureBackend()
        let worker = composition(backend)
        let show = try request(["show", "A"])
        let output = try transport(worker.execute(show) {}, show, marked: false)
        #expect(output.display?.lists["fixture-list"] == "Inbox")
        #expect(try output.text().contains("list=Inbox (fixture-list)"))
        #expect(!String(decoding: try output.json(), as: UTF8.self).contains("display"))
        let jsonShow = try request(["show", "A", "--json"])
        #expect(try transport(worker.execute(jsonShow) {}, jsonShow, marked: false).display == nil)
    }
}
