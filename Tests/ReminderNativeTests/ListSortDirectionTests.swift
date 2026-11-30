import Foundation
import Testing
import ReminderCore
@testable import ReminderNative

struct ListSortDirectionTests {
    @Test func everyNativeSortingStyleRoundTrips() throws {
        let cases: [(String, ListSort, Bool)] = [
            ("default", .manual, false), ("manual", .manual, false),
            ("displayDate_asc", .due, false), ("displayDate_desc", .due, true),
            ("creationDate_desc", .creation, false), ("creationDate_asc", .creation, true),
            ("priority_desc", .priority, false), ("priority_asc", .priority, true),
            ("title_asc", .title, false), ("title_desc", .title, true)
        ]
        for (native, sort, reverse) in cases {
            #expect(try Translation.listSort(native) == (sort, reverse))
            // `default` is the unset read alias for manual; writes always use `manual`.
            #expect(Translation.sorting(sort, reverse: reverse) == (native == "default" ? "manual" : native))
        }
        #expect(throws: Failure.self) { _ = try Translation.listSort("futureStyle_desc") }
    }

    @Test func nativeListReadProjectsSortAndDirection() throws {
        let raw: [String: Any] = ["id": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", "name": "Work", "pinned": false,
            "groceries": false, "members": [[String: Any]](), "sorting": "title_desc"]
        let list = try Translation.list(raw, defaultID: "other")
        #expect(list.fields.sort == .title)
        #expect(list.fields.reverse)
    }

    @Test func listPatchDirectionRules() throws {
        let sorted = ListFields(name: "Work", sort: .due, reverse: true)
        var patch = ListPatch(); patch.sort = .title
        #expect(try patch.applying(to: sorted).reverse == false)
        patch = ListPatch(); patch.reverse = false
        #expect(try patch.applying(to: sorted).reverse == false)
        patch = ListPatch(); patch.sort = .due
        #expect(try patch.applying(to: sorted).reverse == true)
        patch = ListPatch(); patch.reverse = true
        #expect(try patch.applying(to: ListFields(name: "Work", sort: .due)).reverse == true)
        #expect(throws: Failure.self) { _ = try patch.applying(to: ListFields(name: "Plain")) }
        patch = ListPatch(); patch.sort = .manual; patch.reverse = true
        #expect(throws: Failure.self) { try patch.validate(clear: []) }
        #expect(throws: Failure.self) { try Validation.list(ListFields(name: "Plain", sort: .manual, reverse: true)) }
    }
}
