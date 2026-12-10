import Foundation
import Testing
import ReminderCore
@testable import ReminderCLI

struct DoctorAndTextTests {
    @Test func doctorProbesOnlyWithPriorFullAccessAndNeverPrompts() {
        var probes = 0
        let inspection: (URL) -> (DiagnosticCheck, DiagnosticCheck) = { _ in
            (.init(status: .passed, message: "fixture bundle"), .init(status: .unverified, message: "fixture signature"))
        }
        for authorization in ["notDetermined", "denied", "restricted", "writeOnly", "unavailable"] {
            let result = Doctor.diagnose(authorization: authorization, capabilities: [], allowProbe: true, inspectBundle: inspection) { probes += 1 }
            #expect(result.readProbe.status == .skipped)
        }
        let setup = Doctor.diagnose(authorization: "fullAccess", capabilities: [], allowProbe: false, inspectBundle: inspection) { probes += 1 }
        #expect(setup.readProbe.status == .skipped); #expect(probes == 0)
        let authorized = Doctor.diagnose(authorization: "fullAccess", capabilities: [], allowProbe: true, inspectBundle: inspection) { probes += 1 }
        #expect(authorized.readProbe.status == .passed); #expect(probes == 1)
        #expect(authorized.tccOwnership.status == .unverified)
        let failure = Doctor.diagnose(authorization: "fullAccess", capabilities: [], allowProbe: true, inspectBundle: inspection) { throw Failure(.permission, "Fixture attribution denied") }
        #expect(failure.readProbe.status == .failed); #expect(failure.readProbe.error?.code == .permission)
    }
    @Test func bundleIdentityAndSignatureAreSeparateChecks() throws {
        struct Metadata: Encodable {
            let CFBundleIdentifier = "fixture.reminder"
            let CFBundleExecutable = "reminder"
            let ReminderBuildID = "fixture-build"
            let NSRemindersFullAccessUsageDescription = "Fixture usage"
            let LSUIElement = true
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cli-doctor-\(UUID())")
        let app = directory.appendingPathComponent("Fixture.app"), contents = app.appendingPathComponent("Contents")
        let executable = contents.appendingPathComponent("MacOS/reminder")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: executable)
        try PropertyListEncoder().encode(Metadata()).write(to: contents.appendingPathComponent("Info.plist"))
        var checked: [URL] = []
        let result = Doctor.inspect(executable: executable) { checked.append($0); return .init(status: .passed, message: "Fixture signature") }
        #expect(result.0.status == .passed); #expect(result.1.status == .passed); #expect(checked.map(\.path) == [app.path])
        let outside = Doctor.inspect(executable: directory.appendingPathComponent("reminder")) { _ in Issue.record("No bundle signature should be checked"); return .init(status: .passed, message: "") }
        #expect(outside.0.status == .failed); #expect(outside.1.status == .skipped)
    }
    @Test func helpAndVersionAreConciseLocalAnswers() throws {
        for flag in ["-V", "--version", "version"] {
            let invocation = try CLIParser.parse([flag, "--json"])
            let result = try #require(try localEnvelope(invocation.request)?.result)
            #expect(invocation.json && result.kind == .version)
            #expect(result.version == BuildIdentity.version && result.buildID == BuildIdentity.current)
        }
        let global = try #require(try localEnvelope(CLIParser.parse(["-h"]).request))
        #expect(try global.text().split(separator: "\n", omittingEmptySubsequences: false).count <= 31)
        let command = try #require(try localEnvelope(CLIParser.parse(["sections", "edit", "--help"]).request))
        #expect(command.result?.command == "sections edit")
        let text = try command.text()
        #expect(text.contains("--before") && text.contains("Example:"))
    }
    @Test func overviewCarriesTargetDateNegationAndExampleRules() throws {
        let text = try CLIHelp.text(nil)
        #expect(text.split(separator: "\n", omittingEmptySubsequences: false).count <= 31)
        for rule in ["<id> or exact <title|name>", "multiple targets", "no Z/+08:00", "--no-completed", "--no-due",
                     "--unassigned", "--top-level", "--no-reverse", "never --flag=false", "-y/--yes",
                     "find --today --overdue", "add 'Buy milk' --due 2030-02-03", "done A B"] {
            #expect(text.contains(rule))
        }
    }
    @Test func multilineHelpKeepsGlobalFlagOnUsageAndExplainsNewArguments() throws {
        for (topic, flags) in ["find": ["--priority", "--due", "--due-from", "--due-before"],
            "smart-lists add": ["--tag-match", "--due-past", "--no-location", "--list"],
            "smart-lists edit": ["--clear", "color,icon,tag,date,priority,flagged,list,location"]] {
            let text = try CLIHelp.text(topic)
            #expect(text.split(separator: "\n").first?.hasSuffix("[--json]") == true)
            #expect(flags.allSatisfy { text.contains($0) })
        }
        #expect(try CLIHelp.text("setup").hasPrefix("Usage: reminder setup [--json]"))
    }
    @Test func reminderOutputUsesFlatJSONAndShowsNonemptyDetails() throws {
        let fields = ReminderFields(title: "Buy milk", listID: "L", notes: "Remember oat\nCheck dates", due: .date(CalendarDate(2030, 2, 3)),
            start: .localDateTime(CalendarDate(2030, 2, 2), hour: 9, minute: 30, second: 0),
            recurrence: Recurrence(frequency: .daily, end: .until(CalendarDate(2030, 3, 3))),
            alerts: [EarlyAlert(before: 3, unit: .hours)], location: .gettingInCar, contact: ContactAlert(phones: ["123"]),
            url: "https://example.test", priority: .high, flagged: true, urgent: true, completed: true, tags: ["food", "home"],
            parentID: "P", sectionID: "S", assigneeID: "A")
        let item = Reminder(id: "R", fields: fields, images: [ImageAttachment(id: "I", fileName: "milk.png", contentType: "image/png", byteCount: 9)],
            childIDs: ["C"], creationDate: Date(timeIntervalSince1970: 0))
        let output = try OutputEnvelope(result: ResultDTO(.reminders([item])))
        let text = try output.text()
        #expect(text.hasPrefix("R  [x] Buy milk  due=2030-02-03  start=2030-02-02T09:30:00  !high  [flagged]  [urgent]  #food,#home  list=L\n"))
        for detail in ["notes: Remember oat\n    Check dates", "url: https://example.test", "recurrence:", "alerts: 3 hours before",
                       "location:", "contact:", "parentID: P", "sectionID: S", "assigneeID: A", "images:", "childIDs: C"] {
            #expect(text.contains("\n  " + detail))
        }
        let root = try #require(try JSONSerialization.jsonObject(with: output.json()) as? [String: Any])
        let body = try #require(root["result"] as? [String: Any])
        let row = try #require((body["reminders"] as? [[String: Any]])?.first)
        #expect(row["fields"] == nil)
        #expect(row["title"] as? String == "Buy milk" && row["listID"] as? String == "L")
        #expect((row["alerts"] as? [[String: Any]])?.first?["before"] as? Int == 3)
        #expect(row["creationDate"] as? String == "1970-01-01T00:00:00Z")
        #expect(row["due"] as? String == "2030-02-03")
        #expect(row["start"] as? String == "2030-02-02T09:30:00")
        let recurrence = try #require(row["recurrence"] as? [String: Any])
        let end = try #require(recurrence["end"] as? [String: String])
        #expect(end == ["kind": "until", "value": "2030-03-03"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(OutputEnvelope.self, from: output.json())
        #expect(decoded.result?.reminders == output.result?.reminders)
    }
    @Test func listOutputUsesFlatJSON() throws {
        let list = ReminderList(id: "L", fields: ListFields(name: "Inbox", color: "blue", pinned: true), isDefault: true)
        let output = try OutputEnvelope(result: ResultDTO(.catalog(Catalog(lists: [list]), scope: .lists)))
        #expect(try output.text() == "L  Inbox  [default]  [pinned]  color=blue\n")
        let object = try #require(try JSONSerialization.jsonObject(with: output.json()) as? [String: Any])
        let row = try #require(((object["result"] as? [String: Any])?["lists"] as? [[String: Any]])?.first)
        #expect(row["name"] as? String == "Inbox" && row["pinned"] as? Bool == true && row["fields"] == nil)
        let decoded = try JSONDecoder().decode(OutputEnvelope.self, from: output.json())
        #expect(decoded.result?.lists?.first?.list == list)
    }
    @Test func catalogAndMutationReuseFlatRows() throws {
        let item = Reminder(id: "R", fields: ReminderFields(title: "Task", listID: "L"))
        let list = ReminderList(id: "L", fields: ListFields(name: "Inbox"))
        for result: OperationResult in [.catalog(Catalog(lists: [list])),
                                        .mutation(MutationResult(affectedIDs: [item.id, list.id], reminders: [item], lists: [list]))] {
            let output = try OutputEnvelope(result: ResultDTO(result))
            let object = try #require(try JSONSerialization.jsonObject(with: output.json()) as? [String: Any])
            let body = try #require(object["result"] as? [String: Any])
            let projected = try #require(body[body["kind"] as? String ?? ""] as? [String: Any])
            let row = try #require((projected["lists"] as? [[String: Any]])?.first)
            #expect(row["name"] as? String == "Inbox" && row["fields"] == nil)
            if case .mutation = result {
                let reminder = try #require((projected["reminders"] as? [[String: Any]])?.first)
                #expect(projected["count"] as? Int == 2)
                #expect(reminder["title"] as? String == "Task" && reminder["fields"] == nil)
            }
        }
    }
    @Test func sparseJSONOmitsDefaultsAndRoundTrips() throws {
        func object(_ value: some Encodable) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        }
        func keys(_ value: some Encodable) throws -> Set<String> { Set(try object(value).keys) }

        let item = Reminder(id: "R", fields: ReminderFields(title: "Task", listID: "L"))
        let list = ReminderList(id: "L", fields: ListFields(name: "Inbox"))
        #expect(try keys(ReminderRow(item)) == ["id", "title", "listID"])
        #expect(try keys(ListRow(list)) == ["id", "name"])
        #expect(try keys(OutputEnvelope()) == ["status"])
        #expect(try keys(OutputEnvelope(warnings: ["careful"])) == ["status", "warnings"])
        #expect(try keys(Failure(.notFound, "Missing")) == ["code", "message"])
        #expect(try keys(MutationRow(affectedIDs: ["R"], reminders: [ReminderRow(item)], lists: [], count: 1))
            == ["affectedIDs", "count", "reminders"])
        #expect(try keys(Recurrence(frequency: .daily)) == ["frequency"])
        #expect(try keys(ContactAlert(phones: ["1"])) == ["phones"])

        let empty = try object(OutputEnvelope(result: ResultDTO(.reminders([]))))
        let body = try #require(empty["result"] as? [String: Any])
        #expect((body["reminders"] as? [Any])?.isEmpty == true)

        let populated = Reminder(id: "R", fields: ReminderFields(title: "Task", listID: "L", notes: "note",
            due: .date(CalendarDate(2030, 1, 2)),
            recurrence: Recurrence(frequency: .weekly, interval: 2, weekdays: [RecurrenceDay(.monday)], end: .count(3)),
            alerts: [EarlyAlert(before: 2, unit: .hours)], location: .gettingInCar, contact: ContactAlert(phones: ["1"]),
            url: "https://example.test", priority: .high, flagged: true, urgent: true, completed: true, tags: ["home"],
            parentID: "P", sectionID: "S", position: .after("A"), assigneeID: "M"),
            images: [ImageAttachment(id: "I", fileName: "a.png", contentType: "image/png", byteCount: 3)], childIDs: ["C"],
            creationDate: Date(timeIntervalSince1970: 0), lastModifiedDate: Date(timeIntervalSince1970: 1),
            completionDate: Date(timeIntervalSince1970: 2))
        let fullList = ReminderList(id: "L", fields: ListFields(name: "Inbox", color: "blue", icon: "star", groupID: "G",
            pinned: true, kind: .groceries, sort: .due, reverse: true, position: .first), isDefault: true,
            members: [Member(id: "M", name: "Doe")])
        var output = try OutputEnvelope(result: ResultDTO(.mutation(MutationResult(affectedIDs: ["R", "L"],
            reminders: [populated], lists: [fullList]))))
        output.warnings = ["careful"]
        let encoded = try output.json()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(OutputEnvelope.self, from: encoded)
        #expect(try decoded.json() == encoded)
        #expect(decoded.result?.mutation?.reminders.first?.reminder == populated)
        #expect(decoded.result?.mutation?.lists.first?.list == fullList)
        let failed = OutputEnvelope.failure(Failure(.permission, "Denied", underlyingCode: .sandbox))
        #expect(try decoder.decode(OutputEnvelope.self, from: failed.json()).error == failed.error)
    }
    @Test func savingImageReplacesFileAndOmitsBase64FromReceipt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cli-image-output-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([9]).write(to: url)
        let image = ImageInput(fileName: "example.png", contentType: "image/png", bytes: Data([1, 2, 3]))
        var output = try OutputEnvelope(result: ResultDTO(.image(image)))
        #expect(String(decoding: try output.json(), as: UTF8.self).contains(#""bytes":"AQID""#))
        try saveImage(&output, to: url.path)
        #expect(try Data(contentsOf: url) == image.bytes)
        #expect(output.result?.bytes == nil && output.result?.byteCount == 3 && output.result?.savedPath == url.path)
        let json = try #require(try JSONSerialization.jsonObject(with: output.json()) as? [String: Any])
        let receipt = try #require(json["result"] as? [String: Any])
        #expect(receipt["kind"] as? String == "image" && receipt["bytes"] == nil)
        #expect(receipt["savedPath"] as? String == url.path)
    }
    @Test func structuralHelpAndMultiTargetShowDedup() throws {
        let findHelp = try CLIHelp.text("find")
        for flag in ["--section", "--no-section", "--assignee", "--unassigned", "--has-assignee",
                     "--parent", "--top-level", "--subtasks", "--has-children", "--no-children", "--sort", "--reverse"] {
            #expect(findHelp.contains(flag))
        }
        #expect(try CLIHelp.text("show").contains("--include-subtasks"))
        let item = Reminder(id: "R", fields: ReminderFields(title: "Task", listID: "L"))
        let twin = Reminder(id: "r", fields: ReminderFields(title: "Task", listID: "L"))
        let child = Reminder(id: "C", fields: ReminderFields(title: "Child", listID: "L", parentID: "R"))
        let items: [OperationItemResult] = [
            OperationItemResult(index: 0, status: .ok, result: .reminders([item]), error: nil, warnings: [], mutated: false),
            OperationItemResult(index: 1, status: .ok, result: .reminders([twin, child]), error: nil, warnings: [], mutated: false)
        ]
        let output = try Presentation.output(.operations(items: items, totalCount: 2, display: nil))
        #expect(output.result?.reminders?.map(\.reminder.id) == ["R", "C"])
    }

    @Test func plainTextResolvesNamesAndIndentsNestedSubtasksWithoutChangingJSON() throws {
        let list = ReminderList(id: "L", fields: ListFields(name: "Inbox", groupID: "G", kind: .groceries, sort: .due, reverse: true),
                                members: [Member(id: "A", name: "Doe")])
        let parent = Reminder(id: "P", fields: ReminderFields(title: "Parent", listID: "L", sectionID: "S", assigneeID: "A"))
        let child = Reminder(id: "C", fields: ReminderFields(title: "Child", listID: "L", parentID: "P"))
        let display = DisplayDirectory(lists: ["l": "Inbox"], groups: ["g": "Home"], sections: ["s": "Today"],
                                       members: ["a": "Doe"], reminders: ["p": "Parent"])

        var rows = try OutputEnvelope(result: ResultDTO(.reminders([parent, child])))
        rows.display = display
        let text = try rows.text().split(separator: "\n").map(String.init)
        #expect(text[0].hasPrefix("P  [ ] Parent") && text[0].contains("list=Inbox (L)"))
        #expect(text.contains("  sectionID: Today (S)") && text.contains("  assigneeID: Doe (A)"))
        #expect(text.contains { $0.hasPrefix("  ↳ C  [ ] Child") && $0.contains("list=Inbox (L)") })
        #expect(text.contains("    parentID: Parent (P)"))
        #expect(!String(decoding: try rows.json(), as: UTF8.self).contains("display"))

        var lists = try OutputEnvelope(result: ResultDTO(.catalog(Catalog(lists: [list]), scope: .lists)))
        lists.display = display
        #expect(try lists.text() == "L  Inbox  [groceries]  group=Home (G)  sort=due:reverse  members=Doe(A)\n")
        #expect(!String(decoding: try lists.json(), as: UTF8.self).contains("display"))

        let loose = try OutputEnvelope(result: ResultDTO(.reminders([child])))
        #expect(try loose.text().hasPrefix("C  [ ] Child"))
    }
}
