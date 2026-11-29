import Foundation
import Testing
import ReminderCore
@testable import ReminderCLI

struct ParserTests {
    private func operations(_ args: [String]) throws -> [Command] {
        guard case .worker(.operations(let commands, batchMode: false)) = try CLIParser.parse(args).request else {
            throw invalid("Expected CLI operations")
        }
        return commands
    }

    @Test func addSharesFlatOptionsAndParsesCivilDateAndTriggers() throws {
        let commands = try operations(["add", "Trip", "Hotel", "--json", "--list=Inbox", "--due", "2030-02-03T09:30", "--start=2030-02-02",
            "--repeat", "monthly", "--every=2", "--weekdays", "1mon,-1fri", "--month-days", "1,15", "--months", "1,12",
            "--until", "2031-01-01", "--alert", "30m,2h", "--alert=1mo", "--place", "Station", "--lat=31.2", "--lon", "-121.5",
            "--when", "leaving", "--address", "Central", "--contact-phone", "+1234,+5678", "--contact-email", "a@example.test",
            "--parent", "P", "--section", "S", "--after", "Other trip", "--assignee", "me", "--url=https://example.test",
            "--tags=travel,work", "--tag", "urgent", "--flagged", "--urgent", "--no-completed", "--priority", "high"])
        #expect(commands.count == 2)
        let expected = ReminderFields(title: "Trip", listID: "Inbox", due: .localDateTime(CalendarDate(2030, 2, 3), hour: 9, minute: 30, second: 0),
            start: .date(CalendarDate(2030, 2, 2)), recurrence: Recurrence(frequency: .monthly, interval: 2,
                weekdays: [RecurrenceDay(.monday, ordinal: 1), RecurrenceDay(.friday, ordinal: -1)], monthDays: [1, 15], months: [1, 12], end: .until(CalendarDate(2031, 1, 1))),
            earlyAlerts: [EarlyAlert(before: 30, unit: .minutes), EarlyAlert(before: 2, unit: .hours), EarlyAlert(before: 1, unit: .months)],
            location: .place(title: "Station", latitude: 31.2, longitude: -121.5, radius: 100, address: "Central", when: .leaving),
            contact: ContactAlert(phones: ["+1234", "+5678"], emails: ["a@example.test"]), url: "https://example.test", priority: .high,
            flagged: true, urgent: true, tags: ["travel", "work", "urgent"], parentID: "P", sectionID: "S", position: .after("Other trip"), assigneeID: "me")
        var second = expected
        second.title = "Hotel"
        #expect(commands == [.create(ReminderDraft(fields: expected)), .create(ReminderDraft(fields: second))])
    }

    @Test func sparseEditAndOptionalVersions() throws {
        var patch = ReminderPatch()
        patch.title = .set("New")
        patch.notes = .clear
        patch.earlyAlerts = .clear
        patch.location = .set(.gettingOutOfCar)
        patch.completed = .set(false)
        patch.removeImageIDs = ["A", "B", "C"]
        #expect(try operations(["edit", "id", "--title=New", "--clear=notes,alerts", "--car=out", "--no-completed",
            "--remove-image=A,B", "--remove-image", "C"]) == [.update(id: "id", version: nil, patch: patch)])
        #expect(try operations(["done", "a", "b"]) == [.complete(id: "a", version: nil, completed: true), .complete(id: "b", version: nil, completed: true)])
        #expect(try operations(["undo", "a", "--expect-version=latest"]) == [.complete(id: "a", version: "latest", completed: false)])
        #expect(try operations(["delete", "a", "b"]) == [.delete(id: "a", version: nil), .delete(id: "b", version: nil)])
        #expect(try operations(["restore", "a", "b", "--list", "Work"]) == [.restore(id: "a", list: "Work"), .restore(id: "b", list: "Work")])
        let literal = try CLIParser.parse(["show", "--", "--help", "--json", "-x"])
        #expect(!literal.json)
        #expect(literal.request == .worker(.operations([.show("--help"), .show("--json"), .show("-x")], batchMode: false)))
    }

    @Test func findFiltersAndContainers() throws {
        guard case .find(let query) = try operations(["find", "milk", "--matching=prefix", "--include-completed", "--no-completed", "--flagged",
            "--no-urgent", "--repeating", "--no-location", "--has-due", "--exclude-tags=home,travel", "--tag=work", "--tag-match=any", "--limit=5", "--offset=2"]).first else {
            Issue.record("Expected query"); return
        }
        #expect(query.text == "milk" && query.matching == .prefix && query.tagMatch == .any)
        #expect(query.includeCompleted && query.completed == false && query.flagged == true && query.urgent == false)
        #expect(query.repeating == true && query.hasLocation == false && query.hasDueDate == true)
        #expect(query.tags == ["work"] && query.excludeTags == ["home", "travel"] && query.limit == 5 && query.offset == 2)
        #expect(try operations(["lists", "add", "Work", "--pinned", "--sort=due", "--kind=groceries", "--after=Inbox"]) ==
            [.list(.create(ListFields(name: "Work", pinned: true, kind: .groceries, sort: .due, position: .after("Inbox"))))])
        #expect(try operations(["lists", "clear-completed", "L", "-y"]) == [.list(.clearCompleted("L", confirmed: true))])
        #expect(try operations(["sections", "add", "Later", "--list=L", "--after=Today"]) == [.section(.create(list: "L", name: "Later", position: .after("Today")))])
        #expect(try operations(["sections", "edit", "S", "--list=L", "--before=Next"]) == [.section(.update(list: "L", section: "S", patch: SectionPatch(position: .before("Next"))))])
        #expect(try operations(["groups", "rename", "Old", "New"]) == [.group(.rename("Old", name: "New"))])
        #expect(try operations(["tags", "rename", "old", "new"]) == [.tag(.rename("old", name: "new"))])
        #expect(try operations(["templates", "add", "Weekly", "--from-list", "Work", "--include-completed"]) == [.template(.create(name: "Weekly", list: "Work", includeCompleted: true))])
        let filters = #"[{"kind":"date","value":{"kind":"range","from":"2030-01-01","before":"2031-01-01"}}]"#
        #expect(try operations(["smart-lists", "add", "Soon", "--filters", filters]) == [.smartList(.create(SmartListDraft(name: "Soon", filters: [.date(.range(from: CalendarDate(2030, 1, 1), before: CalendarDate(2031, 1, 1)))])))])
    }

    @Test(arguments: [
        ["done", "a", "b", "--expect-version=token"], ["edit", "A", "--expect-version="], ["edit", "A"],
        ["edit", "A", "--notes=x", "--clear=notes"], ["edit", "A", "--clear=notes,notes"], ["find", "a", "--text=b"],
        ["find", "--flagged", "--no-flagged"], ["find", "--limit=4", "--limit", "5"], ["find", "--completed=false"],
        ["add", "X", "--due=2030-02-03T09:30Z"], ["add", "X", "--due=2030-02-03T09:30+08:00"],
        ["add", "X", "--due=2030-02-29"], ["add", "X", "--before=A", "--after=B"],
        ["edit", "A", "--lat=3"], ["edit", "A", "--car=in", "--place=X"], ["edit", "A", "--every=2"],
        ["edit", "A", "--repeat=daily", "--count=3", "--until=2030-01-01"], ["image", "R", "I"],
        ["groups", "delete", "G"], ["sections", "delete", "S", "--yes"], ["templates", "add", "T"],
        ["smart-lists", "add", "Soon", "--filters", #"[{"kind":"date","value":{"kind":"range","from":"2030-01-01T00:00"}}]"#],
    ]) func invalidGrammar(_ args: [String]) {
        #expect(throws: Failure.self) { try CLIParser.parse(args) }
    }

    @Test func batchFileAndStdinUseTheSameCommands() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cli-batch-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"op":"add","title":"Trip","due":"2030-03-04","tags":["a","b"]},{"op":"done","id":"--literal"},{"op":"find","text":"Trip","flagged":false,"limit":7},{"op":"sections edit","id":"S","list":"L","before":"N"}]"#.utf8).write(to: url)
        let invocation = try CLIParser.parse(["batch", "--file=\(url.path)", "--json"])
        #expect(invocation.json)
        let expected = try operations(["add", "Trip", "--due=2030-03-04", "--tags=a,b"]) + operations(["done", "--", "--literal"])
            + operations(["find", "Trip", "--no-flagged", "--limit=7"]) + operations(["sections", "edit", "S", "--list=L", "--before=N"])
        #expect(invocation.request == .worker(.operations(expected, batchMode: true)))
        let stdin = try FileHandle(forReadingFrom: url)
        defer { try? stdin.close() }
        #expect(try CLIParser.parse(["batch"], stdin: stdin).request == invocation.request)
        try Data(#"[{"op":"done","id":"A"},{"op":"add","title":"B","due":"2030-03-04Z"}]"#.utf8).write(to: url)
        #expect(throws: Failure.self) { try CLIParser.parse(["batch", "--file", url.path]) }
    }

    @Test func imageReadsOnlyBoundedRegularFilesAndInfersType() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cli-image-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jpeg = directory.appendingPathComponent("one.jpeg"), magic = directory.appendingPathComponent("no-extension")
        try Data([0xff, 0xd8, 0xff, 0xd9]).write(to: jpeg)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg=="))
        try png.write(to: magic)
        guard case .create(let draft) = try operations(["add", "Pictures", "--image=\(jpeg.path),\(magic.path)"]).first else {
            Issue.record("Expected draft"); return
        }
        #expect(draft.images.map(\.contentType) == ["image/jpeg", "image/png"])
        #expect(draft.images[1].bytes == png)
        #expect(throws: Failure.self) { try operations(["add", "X", "--image=\(directory.path)"]) }
        let handle = try FileHandle(forWritingTo: jpeg)
        try handle.truncate(atOffset: 16 * 1024 * 1024 + 1)
        try handle.close()
        #expect(throws: Failure.self) { try operations(["add", "X", "--image=\(jpeg.path)"]) }
        let invocation = try CLIParser.parse(["image", "R", "I", "--out=\(jpeg.path)"])
        #expect(invocation.imageOut == jpeg.path)
        #expect(invocation.request == .worker(.operations([.image(reminderID: "R", imageID: "I")], batchMode: false)))
    }
}
