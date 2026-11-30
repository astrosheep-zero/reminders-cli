import Foundation
import Testing
import ReminderCore
@testable import ReminderCLI

struct ParserTests {
    private func operations(_ args: [String]) throws -> [Command] {
        guard case .worker(.operations(let commands, batchMode: false, _)) = try CLIParser.parse(args).request else {
            throw invalid("Expected CLI operations")
        }
        return commands
    }

    @Test func addSharesFlatOptionsAndParsesCivilDateAndTriggers() throws {
        let commands = try operations(["add", "Trip", "Hotel", "--json", "--list=Inbox", "--due", "2030-02-03T09:30", "--start=2030-02-02",
            "--repeat", "monthly", "--every=2", "--weekdays", "1mon,-1fri", "--month-days", "1,15", "--months", "1,12",
            "--until", "2031-01-01", "--alert", "30m,2h", "--alert=1mo", "--place", "Station", "--lat=31.2", "--lon", "-121.5",
            "--when", "leaving", "--address", "Central", "--contact-phone", "+1234,+5678", "--contact-phone", "+9876", "--contact-email", "a@example.test",
            "--parent", "P", "--section", "S", "--after", "Other trip", "--assignee", "me", "--url=https://example.test",
            "--tags=travel,work", "--tag", "urgent", "--flagged", "--urgent", "--no-completed", "--priority", "high"])
        #expect(commands.count == 2)
        var expected = ReminderDraft(fields: ReminderFields(title: "Trip", listID: "Inbox"))
        expected.fields.due = .localDateTime(CalendarDate(2030, 2, 3), hour: 9, minute: 30, second: 0)
        expected.fields.start = .date(CalendarDate(2030, 2, 2))
        expected.fields.recurrence = Recurrence(frequency: .monthly, interval: 2,
            weekdays: [RecurrenceDay(.monday, ordinal: 1), RecurrenceDay(.friday, ordinal: -1)], monthDays: [1, 15], months: [1, 12], end: .until(CalendarDate(2031, 1, 1)))
        expected.fields.alerts = [EarlyAlert(before: 30, unit: .minutes), EarlyAlert(before: 2, unit: .hours), EarlyAlert(before: 1, unit: .months)]
        expected.fields.location = .place(title: "Station", latitude: 31.2, longitude: -121.5, radius: 100, address: "Central", when: .leaving)
        expected.fields.contact = ContactAlert(phones: ["+1234,+5678", "+9876"], emails: ["a@example.test"])
        expected.fields.url = "https://example.test"
        expected.fields.priority = .high
        expected.fields.flagged = true
        expected.fields.urgent = true
        expected.fields.tags = ["travel", "work", "urgent"]
        expected.fields.parentID = "P"
        expected.fields.sectionID = "S"
        expected.fields.position = .after("Other trip")
        expected.fields.assigneeID = "me"
        var second = expected
        second.fields.title = "Hotel"
        #expect(commands == [.create(expected), .create(second)])
    }

    @Test func sparseEditAndOptionalVersions() throws {
        var patch = ReminderPatch()
        patch.title = .set("New")
        patch.notes = .clear
        patch.alerts = .clear
        patch.recurrence = .clear
        patch.tags = .clear
        patch.location = .set(.gettingOutOfCar)
        patch.completed = .set(false)
        patch.removeImageIDs = ["A,B", "C"]
        #expect(try operations(["edit", "id", "--title=New", "--clear=notes,alert,repeat,tag", "--car=out", "--no-completed",
            "--remove-image=A,B", "--remove-image", "C"]) == [.update(id: "id", version: nil, patch: patch)])
        #expect(try operations(["edit", "id", "--title=New", "--clear=notes,alerts,recurrence,tags", "--car=out", "--no-completed",
            "--remove-image=A,B", "--remove-image", "C"]) == [.update(id: "id", version: nil, patch: patch)])
        #expect(try operations(["done", "a", "b"]) == [.complete(id: "a", version: nil, completed: true), .complete(id: "b", version: nil, completed: true)])
        #expect(try operations(["undo", "a", "--expect-version=latest"]) == [.complete(id: "a", version: "latest", completed: false)])
        #expect(try operations(["delete", "a", "b"]) == [.delete(id: "a", version: nil), .delete(id: "b", version: nil)])
        #expect(try operations(["restore", "a", "b", "--list", "Work"]) == [.restore(id: "a", list: "Work"), .restore(id: "b", list: "Work")])
        let literal = try CLIParser.parse(["show", "--", "--help", "--json", "-x"])
        #expect(!literal.json)
        #expect(literal.request == .worker(.operations([.show("--help"), .show("--json"), .show("-x")], batchMode: false, display: true)))
    }

    @Test func findFiltersAndContainers() throws {
        guard case .find(let query) = try operations(["find", "milk", "--matching=prefix", "--include-completed", "--no-completed", "--flagged",
            "--no-urgent", "--repeating", "--no-location", "--has-due", "--exclude-tags=home,travel", "--tag=work", "--tag-match=any",
            "--priority=none", "--due-from=2030-02-03T09:30", "--due-before=2030-02-04", "--limit=5", "--offset=2"]).first else {
            Issue.record("Expected query"); return
        }
        #expect(query.text == "milk" && query.matching == .prefix && query.tagMatch == .any)
        #expect(query.includeCompleted && query.completed == false && query.flagged == true && query.urgent == false)
        #expect(query.repeating == true && query.hasLocation == false && query.hasDueDate == true)
        #expect(query.tags == ["work"] && query.excludeTags == ["home", "travel"] && query.limit == 5 && query.offset == 2)
        #expect(query.priority == Priority.none && query.dueFrom?.iso8601 == "2030-02-03T09:30:00" && query.dueBefore?.iso8601 == "2030-02-04")
        var exact = ReminderQuery()
        exact.due = .date(CalendarDate(2030, 2, 3))
        #expect(try operations(["find", "--due=2030-02-03"]) == [.find(exact)])
        #expect(try operations(["lists", "add", "Work", "--pinned", "--sort=due", "--kind=groceries", "--after=Inbox"]) ==
            [.list(.create(ListFields(name: "Work", pinned: true, kind: .groceries, sort: .due, position: .after("Inbox"))))])
        #expect(try operations(["lists", "clear-completed", "L", "-y"]) == [.list(.clearCompleted("L", confirmed: true))])
        #expect(try operations(["sections", "add", "Later", "--list=L", "--after=Today"]) == [.section(.create(list: "L", name: "Later", position: .after("Today")))])
        #expect(try operations(["sections", "edit", "S", "--list=L", "--before=Next"]) == [.section(.update(list: "L", section: "S", patch: SectionPatch(position: .before("Next"))))])
        #expect(try operations(["groups", "edit", "Old", "--name", "New"]) == [.group(.rename("Old", name: "New"))])
        #expect(try operations(["tags", "edit", "old", "--name=new"]) == [.tag(.rename("old", name: "new"))])
        #expect(try operations(["templates", "add", "Weekly", "--from-list", "Work", "--include-completed"]) == [.template(.create(name: "Weekly", list: "Work", includeCompleted: true))])
    }

    @Test func flatSmartListFiltersAndSparseClear() throws {
        let commands = try operations(["smart-lists", "add", "Soon", "--tags=work,home", "--tag-match=any", "--match=any",
            "--due=2032-02-29", "--priority=high", "--priorities=low,medium", "--no-flagged", "--list=Work, Today", "--lists=Other", "--car=out"])
        #expect(commands == [.smartList(.create(SmartListDraft(name: "Soon", match: .any, filters: [
            .tags(["work", "home"], match: .any), .date(.range(from: CalendarDate(2032, 2, 29), before: CalendarDate(2032, 3, 1))),
            .priorities([.high, .low, .medium]), .flagged(false), .lists(["Work, Today", "Other"]), .location(.gettingOutOfCar)])))])
        var patch = SmartListPatch()
        patch.filters = [.date(.relative(past: 0, future: 2, unit: .months)), .location(.none)]
        #expect(try operations(["smart-lists", "edit", "Soon", "--clear=tags,priority,lists", "--due-in=2mo", "--no-location"]) ==
            [.smartList(.update("Soon", patch, clear: [.tags, .priorities, .lists]))])
        for (flags, date): ([String], DateFilter) in [(["--no-due"], .none), (["--has-due"], .any),
            (["--due-past=3h"], .relative(past: 3, future: 0, unit: .hours)),
            (["--due-from=2030-01-01", "--due-before=2031-01-01"], .range(from: CalendarDate(2030, 1, 1), before: CalendarDate(2031, 1, 1)))] {
            #expect(try operations(["smart-lists", "add", "Date"] + flags) == [.smartList(.create(SmartListDraft(name: "Date", filters: [.date(date)])))])
        }
    }

    @Test(arguments: [
        ["done", "a", "b", "--expect-version=token"], ["edit", "A", "--expect-version="], ["edit", "A"],
        ["edit", "A", "--notes=x", "--clear=notes"], ["edit", "A", "--clear=notes,notes"], ["find", "a", "--text=b"],
        ["find", "--flagged", "--no-flagged"], ["find", "--limit=4", "--limit", "5"], ["find", "--completed=false"],
        ["add", "X", "--due=2030-02-03T09:30Z"], ["add", "X", "--due=2030-02-03T09:30+08:00"],
        ["add", "X", "--due=2030-02-29"], ["add", "X", "--before=A", "--after=B"],
        ["add", "X", "--first", "--last"], ["edit", "A", "--first", "--before=B"],
        ["edit", "A", "--last", "--after=B"], ["add", "X", "--first=false"], ["add", "X", "--last=false"],
        ["edit", "A", "--lat=3"], ["edit", "A", "--car=in", "--place=X"], ["edit", "A", "--every=2"],
        ["edit", "A", "--repeat=daily", "--count=3", "--until=2030-01-01"], ["image", "R", "I"],
        ["groups", "delete", "G"], ["sections", "delete", "S", "--yes"], ["templates", "add", "T"],
        ["find", "--due=2030-02-03", "--due-from=2030-02-03"], ["find", "--due=2030-02-03", "--no-due"],
        ["find", "--due-from=2030-02-04", "--due-before=2030-02-04"], ["find", "--smart-list=Inbox", "--priority=high"],
        ["add", "A", "--list=L", "--lists=M"], ["edit", "A", "--priority=high", "--priorities=low"],
        ["find", "--list=L", "--list=L"], ["find", "--priority=low,medium"], ["edit", "A", "--clear=alert,alerts"],
        ["groups", "rename", "Old", "New"], ["tags", "rename", "old", "new"], ["tags", "edit", "old"],
        ["smart-lists", "add", "Soon", "--filters", "[]"], ["smart-lists", "add", "Soon"],
        ["smart-lists", "add", "Soon", "--tag-match=any", "--flagged"], ["smart-lists", "add", "Soon", "--priority=none"],
        ["smart-lists", "add", "Soon", "--no-due", "--due-in=1w"], ["smart-lists", "add", "Soon", "--due-in=5m"],
        ["smart-lists", "add", "Soon", "--due=2030-01-01T00:00"], ["smart-lists", "add", "Soon", "--no-location", "--car=in"],
        ["smart-lists", "edit", "Soon", "--clear=tag,tags"], ["smart-lists", "edit", "Soon", "--clear=due", "--has-due"],
        ["find", "--reverse"], ["find", "--section=S", "--no-section"], ["find", "--assignee=me", "--unassigned"],
        ["find", "--parent=P", "--top-level"], ["find", "--subtasks", "--has-parent"], ["find", "--subtasks=false"],
        ["find", "--assignee=me", "--no-assignee"], ["find", "--sort=random"], ["show", "A", "--subtasks=false"],
        ["lists add", "L", "--reverse"], ["lists add", "L", "--sort=manual", "--reverse"],
        ["lists edit", "L", "--sort=manual", "--reverse"], ["lists edit", "L", "--reverse=false"],
    ]) func invalidGrammar(_ args: [String]) {
        #expect(throws: Failure.self) { try CLIParser.parse(args) }
    }

    @Test func listSortDirectionsParseReverseAndNoReverse() throws {
        var patch = ListPatch(); patch.sort = .due; patch.reverse = true
        #expect(try operations(["lists add", "Work", "--sort=due", "--reverse"])
            == [.list(.create(ListFields(name: "Work", sort: .due, reverse: true)))])
        patch = ListPatch(); patch.reverse = true
        #expect(try operations(["lists edit", "Work", "--reverse"]) == [.list(.update("Work", patch, clear: []))])
        patch = ListPatch(); patch.reverse = false
        #expect(try operations(["lists edit", "Work", "--no-reverse"]) == [.list(.update("Work", patch, clear: []))])
        patch = ListPatch(); patch.sort = .title; patch.reverse = false
        #expect(try operations(["lists edit", "Work", "--sort=title", "--no-reverse"]) == [.list(.update("Work", patch, clear: []))])
    }

    @Test func edgePositionsParseForEveryContainerAndBatch() throws {
        func patch(_ args: [String]) throws -> ReminderPatch {
            guard case .update(_, _, let patch) = try operations(args).first else { throw invalid("Expected update") }
            return patch
        }
        for (flag, position): (String, Position) in [("--first", .first), ("--last", .last), ("--before=B", .before("B")), ("--after=B", .after("B"))] {
            var expected = ReminderPatch(); expected.position = .set(position)
            #expect(try patch(["edit", "A", flag]) == expected)
        }
        var expected = ReminderPatch(); expected.position = .set(.first)
        #expect(try operations(["add", "X", "--first"]) == [.create(try expected.draft(title: "X"))])
        var listPatch = ListPatch(); listPatch.position = .last
        #expect(try operations(["lists", "add", "Work", "--last"]) == [.list(.create(ListFields(name: "Work", position: .last)))])
        #expect(try operations(["lists", "edit", "Work", "--last"]) == [.list(.update("Work", listPatch))])
        #expect(try operations(["sections", "add", "Later", "--list=L", "--first"]) ==
            [.section(.create(list: "L", name: "Later", position: .first))])
        #expect(try operations(["sections", "edit", "S", "--list=L", "--last"]) ==
            [.section(.update(list: "L", section: "S", patch: SectionPatch(position: .last)))])
        // Batch objects use the same switch keys.
        let batch = try CLIParser.batchCommands(Data(#"[{"op":"add","title":"X","first":true},{"op":"lists edit","id":"Work","last":true}]"#.utf8))
        #expect(batch == [.create(try expected.draft(title: "X")), .list(.update("Work", listPatch))])
    }

    @Test func batchFileAndStdinUseTheSameCommands() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cli-batch-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"[{"op":"add","title":"Trip","due":"2030-03-04","tags":["a","b"]},{"op":"done","id":"--literal"},{"op":"find","text":"Trip","flagged":false,"limit":7},{"op":"sections edit","id":"S","list":"L","before":"N"}]"#.utf8).write(to: url)
        let invocation = try CLIParser.parse(["batch", "--file=\(url.path)", "--json"])
        #expect(invocation.json)
        let expected = try operations(["add", "Trip", "--due=2030-03-04", "--tags=a,b"]) + operations(["done", "--", "--literal"])
            + operations(["find", "Trip", "--no-flagged", "--limit=7"]) + operations(["sections", "edit", "S", "--list=L", "--before=N"])
        #expect(invocation.request == .worker(.operations(expected, batchMode: true, display: false)))
        let stdin = try FileHandle(forReadingFrom: url)
        defer { try? stdin.close() }
        #expect(try CLIParser.parse(["batch", "--json"], stdin: stdin).request == invocation.request)
        try Data(#"[{"op":"done","id":"A"},{"op":"add","title":"B","due":"2030-03-04Z"}]"#.utf8).write(to: url)
        #expect(throws: Failure.self) { try CLIParser.parse(["batch", "--file", url.path]) }
    }

    @Test func batchNegativesTypedValuesAndPositionalTags() throws {
        let input = #"""
        [{"op":"find","no-completed":true,"no-due":true,"no-flagged":true,"no-urgent":true,"no-repeating":true,"no-location":true,"limit":4},
         {"op":"groups edit","id":"Old","name":"New"},{"op":"tags edit","tag":"old","name":"new"},{"op":"tags delete","id":"other","yes":true},
         {"op":"lists add","name":"Unpinned","no-pinned":true},
         {"op":"smart-lists add","name":"Comma","list":["Inbox, Today","Other"],"has-due":false},
         {"op":"add","title":"Recurring","due":"2030-01-01","repeat":"yearly","months":[1,12],"month-days":[-1],"place":"Station","lat":31.2,"lon":-120}]
        """#
        let expected = try operations(["find", "--no-completed", "--no-due", "--no-flagged", "--no-urgent", "--no-repeating", "--no-location", "--limit=4"])
            + operations(["groups", "edit", "Old", "--name=New"]) + operations(["tags", "edit", "old", "--name=new"])
            + operations(["tags", "delete", "other", "--yes"]) + operations(["lists", "add", "Unpinned", "--no-pinned"])
            + operations(["smart-lists", "add", "Comma", "--list=Inbox, Today", "--list=Other", "--no-due"])
            + operations(["add", "Recurring", "--due=2030-01-01", "--repeat=yearly", "--months=1,12", "--month-days=-1", "--place=Station", "--lat=31.2", "--lon=-120"])
        #expect(try CLIParser.batchCommands(Data(input.utf8)) == expected)
    }

    @Test(arguments: [#"{"op":"find","completed":false,"no-completed":true}"#,
        #"{"op":"find","no-due":false}"#, #"{"op":"find","no-location":true,"has-location":false}"#,
        #"{"op":"find","completed":true,"complet\u0065d":false}"#,
        #"{"op":"find","flagged":0}"#, #"{"op":"find","limit":true}"#, #"{"op":"find","priority":["high"]}"#,
        #"{"op":"find","text":null}"#, #"{"op":"find","text":{"value":"x"}}"#, #"{"op":"add","title":"X","first":false}"#,
        #"{"op":"add","title":"X","first":true,"last":true}"#])
    func batchRejectsInvalidShapesAndSwitches(_ object: String) {
        #expect(throws: Failure.self) { try CLIParser.batchCommands(Data("[\(object)]".utf8)) }
    }

    @Test func imageReadsOnlyBoundedRegularFilesAndInfersType() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cli-image-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let jpeg = directory.appendingPathComponent("one,two.jpeg"), magic = directory.appendingPathComponent("no-extension")
        try Data([0xff, 0xd8, 0xff, 0xd9]).write(to: jpeg)
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg=="))
        try png.write(to: magic)
        let commands = try operations(["add", "Pictures", "--image=\(jpeg.path)", "--image", magic.path])
        guard case .create(let draft) = commands.first else { Issue.record("Expected draft"); return }
        let batch = try JSONSerialization.data(withJSONObject: [["op": "add", "title": "Pictures", "image": [jpeg.path, magic.path]]])
        #expect(try CLIParser.batchCommands(batch) == commands)
        #expect(draft.images.map(\.fileName) == ["one,two.jpeg", "no-extension"])
        #expect(draft.images.map(\.contentType) == ["image/jpeg", "image/png"])
        #expect(draft.images[1].bytes == png)
        #expect(throws: Failure.self) { try operations(["add", "X", "--image=\(directory.path)"]) }
        let handle = try FileHandle(forWritingTo: jpeg)
        try handle.truncate(atOffset: 16 * 1024 * 1024 + 1)
        try handle.close()
        #expect(throws: Failure.self) { try operations(["add", "X", "--image=\(jpeg.path)"]) }
        let invocation = try CLIParser.parse(["image", "R", "I", "--out=\(jpeg.path)"])
        #expect(invocation.imageOut == jpeg.path)
        #expect(invocation.request == .worker(.operations([.image(reminderID: "R", imageID: "I")], batchMode: false, display: true)))
    }
    @Test func structuralFindFlagsAndSubtaskShowParse() throws {
        guard case .find(let query) = try operations(["find", "--section=Today", "--assignee=me", "--assignee=Doe, Jane",
            "--has-parent", "--has-children", "--sort=due", "--reverse"]).first else { Issue.record("Expected query"); return }
        #expect(query.section == "Today" && query.hasSection == nil)
        #expect(query.assignees == ["me", "Doe, Jane"])
        #expect(query.hasParent == true && query.hasChildren == true)
        #expect(query.sort == .due && query.reverse)
        guard case .find(let subtasks) = try operations(["find", "--subtasks"]).first else { Issue.record("Expected query"); return }
        #expect(subtasks.hasParent == true)
        guard case .find(let topLevel) = try operations(["find", "--top-level", "--unassigned", "--no-children"]).first else { Issue.record("Expected query"); return }
        #expect(topLevel.hasParent == false && topLevel.hasAssignee == false && topLevel.hasChildren == false)
        guard case .find(let negative) = try operations(["find", "--no-section", "--has-assignee"]).first else { Issue.record("Expected query"); return }
        #expect(negative.hasSection == false && negative.hasAssignee == true)
        #expect(try operations(["show", "A", "--subtasks"]) == [.show("A", includeSubtasks: true)])
        #expect(try operations(["show", "A", "--include-subtasks"]) == [.show("A", includeSubtasks: true)])
        #expect(try operations(["show", "A"]) == [.show("A")])
        #expect(try operations(["show", "A", "B"]) == [.show("A"), .show("B")])
    }
    @Test func batchStructuralFiltersAndSubtaskShow() throws {
        let input = #"[{"op":"find","section":"Today","assignee":["me","Doe, Jane"],"top-level":true,"has-children":true,"sort":"title","reverse":true},{"op":"show","id":"R","include-subtasks":true}]"#
        let expected = try operations(["find", "--section=Today", "--assignee=me", "--assignee=Doe, Jane", "--top-level",
            "--has-children", "--sort=title", "--reverse"]) + operations(["show", "R", "--include-subtasks"])
        #expect(try CLIParser.batchCommands(Data(input.utf8)) == expected)
    }

    @Test func multiTargetEditSharesOnePatchAndGuardsSingleTargetOptions() throws {
        var patch = ReminderPatch()
        patch.notes = .set("note")
        patch.addTags = ["work", "urgent"]
        patch.removeTags = ["old"]
        let commands = try operations(["edit", "A", "B", "--notes=note", "--add-tag=work", "--add-tags=urgent", "--remove-tag=old"])
        #expect(commands == [.update(id: "A", version: nil, patch: patch), .update(id: "B", version: nil, patch: patch)])
        var single = ReminderPatch()
        single.flagged = .set(true)
        #expect(try operations(["edit", "A", "--flagged"]) == [.update(id: "A", version: nil, patch: single)])
    }
    @Test(arguments: [
        ["edit"], ["edit", "A", "B", "--expect-version=token"], ["edit", "A", "B", "--first"],
        ["edit", "A", "B", "--before=B"], ["edit", "A", "B", "--remove-image=image"],
        ["edit", "A", "B", "--title=New", "--clear=title"], ["edit", "A", "--tag=work", "--add-tag=home"],
        ["edit", "A", "--add-tag=work", "--remove-tag=work"], ["add", "A", "--add-tag=work"],
    ]) func invalidEditTargetsAndTagDeltas(_ args: [String]) {
        #expect(throws: Failure.self) { try CLIParser.parse(args) }
    }
    @Test func batchTagDeltasAndDailyFilters() throws {
        let input = #"[{"op":"edit","id":"A","add-tag":"work","remove-tag":["old","stale"]},{"op":"find","today":true},{"op":"find","overdue":true},{"op":"find","today":true,"overdue":true,"sort":"completed","reverse":true}]"#
        var delta = ReminderPatch(); delta.addTags = ["work"]; delta.removeTags = ["old", "stale"]
        var today = ReminderQuery(); today.today = true
        var overdue = ReminderQuery(); overdue.overdue = true
        var union = ReminderQuery(); union.today = true; union.overdue = true; union.sort = .completed; union.reverse = true
        #expect(try CLIParser.batchCommands(Data(input.utf8)) ==
            [.update(id: "A", version: nil, patch: delta), .find(today), .find(overdue), .find(union)])
    }
}
