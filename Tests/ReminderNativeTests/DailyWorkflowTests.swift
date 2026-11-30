import Foundation
import Testing
import ReminderCore
@testable import ReminderNative

struct DailyWorkflowTests {
    private func reminder(_ id: String, due: ReminderDate? = nil, completed: Date? = nil) -> Reminder {
        Reminder(id: id, fields: ReminderFields(title: id, listID: "L", due: due), completionDate: completed)
    }
    private func backend(now: ReminderDate) -> NativeReminderBackend {
        NativeReminderBackend(openBridge: { throw Failure(.io, "No store in unit tests") },
                              permission: { "fullAccess" }, now: { now })
    }
    @Test func completedSortPutsNewestFirstAndNilLastInBothDirections() {
        let items = [reminder("none"), reminder("old", completed: Date(timeIntervalSince1970: 100)),
                     reminder("recent", completed: Date(timeIntervalSince1970: 200))]
        #expect(NativeReminderBackend.sortReminders(items, by: .completed, reverse: false).map(\.id) == ["recent", "old", "none"])
        #expect(NativeReminderBackend.sortReminders(items, by: .completed, reverse: true).map(\.id) == ["old", "recent", "none"])
    }
    @Test func todayAndOverdueFiltersSplitAllDayFromTimedBoundaries() {
        let now = ReminderDate.localDateTime(CalendarDate(2026, 11, 30), hour: 10, minute: 0, second: 0)
        let native = backend(now: now)
        let yesterday = reminder("yesterday", due: .date(CalendarDate(2026, 11, 29)))
        let allDayToday = reminder("allDayToday", due: .date(CalendarDate(2026, 11, 30)))
        let timedToday = reminder("timedToday", due: .localDateTime(CalendarDate(2026, 11, 30), hour: 18, minute: 0, second: 0))
        let timedPast = reminder("timedPast", due: .localDateTime(CalendarDate(2026, 11, 30), hour: 9, minute: 59, second: 0))
        let tomorrow = reminder("tomorrow", due: .date(CalendarDate(2026, 12, 1)))
        let undated = reminder("undated")

        var today = ReminderQuery(); today.today = true
        #expect(native.matchesPostFilter(allDayToday, query: today))
        #expect(native.matchesPostFilter(timedToday, query: today) && native.matchesPostFilter(timedPast, query: today))
        #expect(!native.matchesPostFilter(yesterday, query: today) && !native.matchesPostFilter(tomorrow, query: today))
        #expect(!native.matchesPostFilter(undated, query: today))

        var overdue = ReminderQuery(); overdue.overdue = true
        #expect(native.matchesPostFilter(yesterday, query: overdue))
        #expect(native.matchesPostFilter(timedPast, query: overdue))
        #expect(!native.matchesPostFilter(allDayToday, query: overdue))
        #expect(!native.matchesPostFilter(timedToday, query: overdue))
        #expect(!native.matchesPostFilter(tomorrow, query: overdue))

        var union = ReminderQuery(); union.today = true; union.overdue = true
        for item in [yesterday, allDayToday, timedToday, timedPast] {
            #expect(native.matchesPostFilter(item, query: union))
        }
        #expect(!native.matchesPostFilter(tomorrow, query: union) && !native.matchesPostFilter(undated, query: union))
    }
}
