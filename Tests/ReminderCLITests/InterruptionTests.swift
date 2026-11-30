import Foundation
import Testing
import Darwin
import ReminderCore
@testable import ReminderCLI

/// Compiles the real production frontend, injecting only a protocol fixture worker. No Native store/API.
struct InterruptionTests {
    @Test func fullSizeAttachmentCrossesTheRealFrontendAndWorkerInBothDirections() throws {
        let fixture = try FrontendFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let image = fixture.directory.appendingPathComponent("attachment.png")
        let batch = fixture.directory.appendingPathComponent("batch.json")
        // 0xff produces slash-heavy base64; JSON slash escaping would exceed 24 MiB.
        let bytes = Data(repeating: 0xff, count: 16 * 1024 * 1024)
        try bytes.write(to: image)
        try JSONEncoder().encode([["op": "add", "title": "Upload", "image": image.path],
                                  ["op": "image", "id": "R", "image-id": "I"]]).write(to: batch)
        let child = Process(), pipe = Pipe()
        child.executableURL = fixture.executable
        child.arguments = ["image-wire", batch.path]
        child.standardOutput = pipe
        child.standardError = FileHandle.nullDevice
        try child.run()
        let answer = try #require(try pipe.fileHandleForReading.readToEnd())
        child.waitUntilExit()
        #expect(child.terminationStatus == 0)
        let decoded = try JSONDecoder().decode(OutputEnvelope.self, from: answer)
        #expect(decoded.status == .ok)
        #expect(decoded.result?.items?.map(\.status) == [.ok, .ok])
        #expect(decoded.result?.items?.last?.result?.bytes == bytes)
    }

    @Test func frontendSubprocessInterruptTerminatesAndReapsWorker() throws {
        let fixture = try FrontendFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        for signalNumber in [SIGINT, SIGTERM] {
            for phase in ["before", "after"] {
                let artifact = fixture.directory.appendingPathComponent("\(signalNumber)-\(phase).pid")
                let process = Process(), output = Pipe()
                process.executableURL = fixture.executable; process.arguments = [artifact.path, phase]
                process.standardOutput = output; process.standardError = FileHandle.nullDevice
                try process.run()
                var workerPID: Int32?
                defer {
                    if process.isRunning {
                        if let workerPID { _ = kill(workerPID, SIGKILL) }
                        _ = kill(process.processIdentifier, SIGKILL)
                        process.waitUntilExit()
                    }
                }
                let readyDeadline = ProcessInfo.processInfo.systemUptime + 5
                while !FileManager.default.fileExists(atPath: artifact.path), process.isRunning,
                      ProcessInfo.processInfo.systemUptime < readyDeadline { Thread.sleep(forTimeInterval: 0.01) }
                workerPID = Int32(try String(contentsOf: artifact, encoding: .utf8))
                let pid = try #require(workerPID)
                #expect(kill(process.processIdentifier, signalNumber) == 0)
                let exitDeadline = ProcessInfo.processInfo.systemUptime + 5
                while process.isRunning, ProcessInfo.processInfo.systemUptime < exitDeadline { Thread.sleep(forTimeInterval: 0.01) }
                try #require(!process.isRunning, "Frontend must cancel/reap promptly, not wait for its 30-second deadline")
                process.waitUntilExit()
                #expect(process.terminationReason == .exit)
                #expect(process.terminationStatus == (phase == "after" ? 5 : 6))
                #expect(kill(pid, 0) == -1); #expect(errno == ESRCH, "Disclaimed worker must not be orphaned")
                let data = try output.fileHandleForReading.readToEnd() ?? Data()
                let text = String(decoding: data, as: UTF8.self)
                #expect(text.contains(phase == "after" ? "outcomeUnknown" : "cancelled"))
            }
        }
    }
}

struct FrontendFixture {
    let directory: URL
    let executable: URL
    init() throws {
        let manager = FileManager.default
        directory = manager.temporaryDirectory.appendingPathComponent("cli-interrupt-\(UUID())")
        executable = directory.appendingPathComponent("fixture-frontend")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sourceRoot = root.appendingPathComponent("Sources")
        let shim = sourceRoot.appendingPathComponent("RuntimeShim")
        let moduleMap = directory.appendingPathComponent("module.modulemap")
        try "module RuntimeShim { header \"\(shim.path)/include/RuntimeShim.h\" export * }".write(to: moduleMap, atomically: true, encoding: .utf8)
        let source = directory.appendingPathComponent("main.swift")
        try frontendFixtureSource.write(to: source, atomically: true, encoding: .utf8)
        let imports = ["-I", directory.path, "-Xcc", "-fmodule-map-file=\(moduleMap.path)"]
        func files(_ target: String) throws -> [String] {
            try manager.contentsOfDirectory(atPath: sourceRoot.appendingPathComponent(target).path)
                .filter { $0.hasSuffix(".swift") && $0 != "main.swift" }
                .map { sourceRoot.appendingPathComponent(target + "/" + $0).path }
        }
        do {
            try compile(["clang", "-c", shim.appendingPathComponent("RuntimeShim.c").path, "-I", shim.appendingPathComponent("include").path, "-o", directory.appendingPathComponent("shim.o").path])
            for module in ["ReminderCore", "ReminderRuntime"] {
                let shimObject = module == "ReminderRuntime" ? [directory.appendingPathComponent("shim.o").path] : []
                try compile(["swiftc", "-swift-version", "6", "-package-name", "ReminderFixture", "-emit-library", "-emit-module", "-module-name", module,
                             "-emit-module-path", directory.appendingPathComponent(module + ".swiftmodule").path] + imports + files(module) + shimObject +
                            ["-o", directory.appendingPathComponent("lib" + module + ".dylib").path])
            }
            try compile(["swiftc", "-swift-version", "6", "-package-name", "ReminderFixture"] + imports + files("ReminderCLI") + [source.path,
                         "-L", directory.path, "-lReminderCore", "-lReminderRuntime", "-Xlinker", "-rpath", "-Xlinker", directory.path, "-o", executable.path])
        } catch { try? manager.removeItem(at: directory); throw error }
    }
    private func compile(_ arguments: [String]) throws {
        let log = directory.appendingPathComponent("compiler.log")
        _ = FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log); defer { try? handle.close() }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun"); process.arguments = arguments
        process.standardOutput = handle; process.standardError = handle
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw NSError(domain: "CLIFrontendFixtureCompiler", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(decoding: try Data(contentsOf: log), as: UTF8.self)]) }
    }
}

private let frontendFixtureSource = #"""
import Foundation
import Darwin
import ReminderRuntime
import ReminderCore
final class AttachmentBackend: ReminderBackend {
    var attachment: ImageInput?
    func checkSupport(for command: Command) throws {}
    func catalog(_ scopes: Set<CatalogScope>, listID: String?) throws -> Catalog {
        Catalog(lists: [ReminderList(id: "L", fields: ListFields(name: "Inbox"), isDefault: true)])
    }
    func createReminder(_ draft: ReminderDraft) throws -> MutationResult {
        attachment = draft.images.first
        return MutationResult(affectedIDs: ["R"])
    }
    func reminder(id: String) throws -> Reminder? {
        guard let image = attachment, id == "R" else { return nil }
        return Reminder(id: id, fields: ReminderFields(title: "Upload", listID: "L"),
                        images: [ImageAttachment(id: "I", fileName: image.fileName, contentType: image.contentType, byteCount: image.bytes.count)])
    }
    func image(reminderID: String, imageID: String) throws -> ImageInput {
        guard let attachment, reminderID == "R", imageID == "I" else { throw Failure(.notFound, "Missing attachment") }
        return attachment
    }
}
let args = CommandLine.arguments
if args.count > 1 && args[1] == "worker" {
    let channel = try WorkerChannel(buildID: "fixture-signal")
    let request = try JSONDecoder().decode(WorkerRequest.self, from: channel.readRequest())
    if args[2] == "image-wire" {
        let worker = WorkerComposition(backend: { AttachmentBackend() }, diagnose: { _ in fatalError("No probe required") }, authorize: { fatalError("No authorization required") })
        let output = worker.execute(request) { try channel.mutationStarted() }
        try channel.finish(result: workerPayload(output))
        exit(0)
    }
    precondition(request == .operations([.complete(id: "fixture-id", version: nil, completed: true)], batchMode: false, display: false))
    if args[3] == "after" { try channel.mutationStarted() }
    try String(getpid()).write(toFile: args[2], atomically: true, encoding: .utf8)
    while true { _ = sleep(1) }
} else {
    let client = RuntimeClient(executable: URL(fileURLWithPath: args[0]), arguments: ["worker", args[1], args[2]])
    let input = args[1] == "image-wire" ? ["batch", "--file", args[2], "--json"] : ["done", "fixture-id", "--json"]
    exit(frontend(input, client: client, buildID: "fixture-signal"))
}
"""#
