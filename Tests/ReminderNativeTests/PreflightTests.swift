import Foundation
import Testing
import ReminderKitShim

/// Proves every declared capability token's closed ABI table resolves against
/// the system private framework. No REMStore is opened and no TCC prompt runs.
struct NativePreflightTests {
    @Test func everyCapabilityTokenResolvesAgainstReminderKit() throws {
        let tokens = [
            "reminder.find", "reminder.list", "reminder.title", "tags.read",
            "reminder.create", "reminder.update", "reminder.delete", "reminder.restore",
            "title", "notes", "due", "start", "priority", "flagged", "urgent", "completed",
            "repeat", "early", "tags", "location", "contact", "url", "addImages", "removeImages",
            "assigneeID", "listID", "position", "sectionID",
            "list.create", "list.update", "list.delete",
            "group.create", "group.rename", "section.create", "section.rename", "section.move", "section.delete",
            "smart.create", "smart.update", "smart.delete", "smart.find",
            "template.create", "template.use", "template.delete", "appearance",
            "parentID", "group.delete"
        ]
        var error: NSError?
        #expect(RNPreflight(tokens, &error), "\(error?.localizedDescription ?? "preflight failed")")
        #expect(error == nil)
    }
}
