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
            #expect(result.version == "0.4.0" && result.buildID == BuildIdentity.current)
        }
        let global = try #require(try localEnvelope(CLIParser.parse(["-h"]).request))
        #expect(try global.text().split(separator: "\n", omittingEmptySubsequences: false).count <= 31)
        let command = try #require(try localEnvelope(CLIParser.parse(["sections", "edit", "--help"]).request))
        #expect(command.result?.command == "sections edit")
        let text = try command.text()
        #expect(text.contains("--before") && text.contains("Example:"))
    }
    @Test func reminderOutputUsesCivilDatesAndUTCMetadata() throws {
        let fields = ReminderFields(title: "Buy milk", listID: "L", due: .date(CalendarDate(2030, 2, 3)),
            start: .localDateTime(CalendarDate(2030, 2, 2), hour: 9, minute: 30, second: 0),
            recurrence: Recurrence(frequency: .daily, end: .until(CalendarDate(2030, 3, 3))))
        let item = Reminder(id: "R", fields: fields, creationDate: Date(timeIntervalSince1970: 0))
        let output = OutputEnvelope(result: ResultDTO(.reminders([item])))
        let text = try output.text()
        #expect(text.contains("due=2030-02-03  start=2030-02-02T09:30:00"))
        #expect(text.contains(try item.version()))
        let root = try #require(try JSONSerialization.jsonObject(with: output.json()) as? [String: Any])
        let body = try #require(root["result"] as? [String: Any])
        let row = try #require((body["reminders"] as? [[String: Any]])?.first)
        let record = try #require(row["fields"] as? [String: Any])
        #expect(row["creationDate"] as? String == "1970-01-01T00:00:00Z")
        #expect(record["due"] as? String == "2030-02-03")
        #expect(record["start"] as? String == "2030-02-02T09:30:00")
        let recurrence = try #require(record["recurrence"] as? [String: Any])
        let end = try #require(recurrence["end"] as? [String: String])
        #expect(end == ["kind": "until", "value": "2030-03-03"])
        #expect(row["version"] as? String == (try item.version()))
    }
    @Test func savingImageReplacesFileAndOmitsBase64FromReceipt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cli-image-output-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([9]).write(to: url)
        let image = ImageInput(fileName: "example.png", contentType: "image/png", bytes: Data([1, 2, 3]))
        var output = OutputEnvelope(result: ResultDTO(.image(image)))
        #expect(String(decoding: try output.json(), as: UTF8.self).contains(#""bytes":"AQID""#))
        try saveImage(&output, to: url.path)
        #expect(try Data(contentsOf: url) == image.bytes)
        #expect(output.result?.bytes == nil && output.result?.byteCount == 3 && output.result?.savedPath == url.path)
        let json = try #require(try JSONSerialization.jsonObject(with: output.json()) as? [String: Any])
        let receipt = try #require(json["result"] as? [String: Any])
        #expect(receipt["kind"] as? String == "image" && receipt["bytes"] == nil)
        #expect(receipt["savedPath"] as? String == url.path)
    }
}
