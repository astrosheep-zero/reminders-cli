import Foundation
import ReminderCore

struct Invocation: Equatable {
    enum Request: Equatable { case version, help(String?), worker(WorkerRequest) }
    var request: Request
    var json: Bool
    var imageOut: String? = nil

    static func prefix(_ arguments: [String]) -> ArraySlice<String> { arguments.prefix { $0 != "--" } }
}

func invalid(_ message: String) -> Failure { Failure(.invalidInput, message) }

enum CLIParser {
    static func parse(_ arguments: [String], stdin: FileHandle = .standardInput) throws -> Invocation {
        let head = Invocation.prefix(arguments)
        let json = head.filter { $0 == "--json" }
        let help = head.filter { $0 == "-h" || $0 == "--help" }
        guard json.count <= 1, help.count <= 1 else { throw invalid("Duplicate global option") }
        var args = head.filter { !["--json", "-h", "--help"].contains($0) } + arguments.dropFirst(head.count)
        var name = args.isEmpty ? "help" : args.removeFirst()
        if let action = args.first, CLIHelp.contains(name + " " + action) { name += " " + args.removeFirst() }
        let wantsJSON = !json.isEmpty
        if name == "help" || !help.isEmpty {
            let topic = name == "help" ? args.joined(separator: " ") : name
            guard topic.isEmpty || CLIHelp.contains(topic) else { throw invalid("Unknown command: \(topic)") }
            return Invocation(request: .help(topic.isEmpty ? nil : topic), json: wantsJSON)
        }
        var input = try Arguments(args), out: String?
        let request: Invocation.Request
        switch name {
        case "-V", "--version", "version": request = .version
        case "setup": request = .worker(.setup)
        case "doctor": request = .worker(.doctor)
        case "batch":
            let path = input.take("file")
            try input.finish(0...0)
            let commands = try batchCommands(readBounded(path, stdin: stdin, label: "Batch input"))
            if !wantsJSON, commands.contains(where: { if case .image = $0 { true } else { false } }) {
                throw invalid("A batch containing image requires --json; use standalone image for --out")
            }
            request = .worker(.operations(commands, batchMode: true))
        default:
            out = name == "image" ? input.take("out") : nil
            if let out { try Validation.name(out) }
            else if name == "image", !wantsJSON { throw invalid("Use image --out <path> or --json") }
            request = .worker(.operations(try commands(name, &input, attachments: AttachmentBudget()), batchMode: false))
            return Invocation(request: request, json: wantsJSON, imageOut: out)
        }
        try input.finish(0...0)
        return Invocation(request: request, json: wantsJSON)
    }

    static func commands(_ name: String, _ a: inout Arguments, attachments: AttachmentBudget) throws -> [Command] {
        let result: [Command]
        let ids = a.positionals
        switch name {
        case "find":
            guard ids.count <= 1 else { throw invalid("find accepts at most one text argument") }
            var query = try a.query()
            guard ids.isEmpty || query.text == nil else { throw invalid("Use positional text or --text, not both") }
            query.text = query.text ?? ids.first
            try Validation.query(query)
            result = [.find(query)]
        case "show", "add", "done", "undo", "delete", "restore":
            guard !ids.isEmpty else { throw invalid("\(name) needs at least one target") }
            if name == "add" {
                let patch = try a.reminderPatch(attachments: attachments, targets: ids.count, edit: false)
                result = try ids.map { title in
                    let fields = try patch.applying(to: ReminderFields(title: title, listID: ""))
                    try Validation.fields(fields, images: patch.addImages, listRequired: false)
                    return .create(ReminderDraft(fields: fields, images: patch.addImages))
                }
            } else if name == "show" { result = ids.map(Command.show) }
            else if name == "restore" {
                let list = a.take("list")
                result = ids.map { .restore(id: $0, list: list) }
            } else {
                let version = try a.version()
                guard version == nil || ids.count == 1 else { throw invalid("--expect-version requires one target") }
                result = ids.map { id in
                    name == "delete" ? .delete(id: id, version: version) : .complete(id: id, version: version, completed: name == "done")
                }
            }
        case "edit":
            result = [try .update(id: a.target(), version: a.version(), patch: a.reminderPatch(attachments: attachments, edit: true))]
        case "image": result = [try .image(reminderID: a.target(count: 2), imageID: ids[1])]
        case "deleted", "catalog":
            try a.finish(0...0)
            return [name == "deleted" ? .deleted : .catalog(.all)]
        default: result = [try a.container(name)]
        }
        try a.finish()
        return result
    }
}

struct Arguments {
    private(set) var positionals: [String]
    private var values: [String: [String]] = [:]
    static let multi: Set<String> = ["tag", "exclude-tag", "clear", "alert", "image", "remove-image", "contact-phone", "contact-email"]
    static let switches: Set<String> = ["flagged", "urgent", "completed", "pinned", "repeating", "has-location", "has-due", "include-completed", "yes"]
    static func key(_ flag: String) -> String {
        ["tags": "tag", "exclude-tags": "exclude-tag", "no-location": "has-location", "no-due": "has-due"][flag] ?? flag
    }
    mutating func insert(_ key: String, _ items: [String]) throws {
        guard Self.multi.contains(key) || values[key] == nil else { throw invalid("Duplicate or conflicting --\(key)") }
        values[key, default: []] += items
    }
    init(positionals: [String]) throws {
        try positionals.forEach(Validation.name)
        self.positionals = positionals
    }
    init(_ tokens: [String]) throws {
        positionals = []
        var args = tokens[...]
        while let token = args.popFirst() {
            if token == "--" {
                positionals.append(contentsOf: args)
                break
            }
            guard token.hasPrefix("-") else {
                positionals.append(token)
                continue
            }
            let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard token == "-y" || token.hasPrefix("--") else { throw invalid("Unknown option \(token)") }
            let flag = token == "-y" ? "yes" : String(parts[0].dropFirst(2))
            let negative = flag.hasPrefix("no-")
            let key = Self.key(["no-completed", "no-flagged", "no-urgent", "no-pinned", "no-repeating"].contains(flag) ? String(flag.dropFirst(3)) : flag)
            if Self.switches.contains(key) {
                guard parts.count == 1 else { throw invalid("Invalid switch \(token)") }
                try insert(key, [negative ? "false" : "true"])
            } else {
                guard let value = parts.count == 2 ? String(parts[1]) : args.popFirst(), !value.hasPrefix("--") || parts.count == 2 else {
                    throw invalid("Missing value for --\(flag)")
                }
                try insert(key, [value])
            }
        }
        try positionals.forEach(Validation.name)
    }

    mutating func take(_ key: String) -> String? { values.removeValue(forKey: key)?.first }
    mutating func require(_ key: String) throws -> String {
        guard let value = take(key), !value.isEmpty else { throw invalid("--\(key) is required") }
        return value
    }
    mutating func version() throws -> String? {
        guard let value = take("expect-version") else { return nil }
        guard !value.isEmpty else { throw invalid("--expect-version must not be empty") }
        return value
    }
    mutating func list(_ key: String) throws -> [String] {
        let parts = (values.removeValue(forKey: key) ?? []).flatMap { $0.components(separatedBy: ",") }
        guard !parts.contains("") else { throw invalid("Empty item in --\(key)") }
        return parts
    }
    mutating func typed<T>(_ key: String, _ parse: (String) -> T?) throws -> T? {
        guard let text = take(key) else { return nil }
        guard let value = parse(text) else { throw invalid("Invalid --\(key): \(text)") }
        return value
    }
    mutating func bool(_ key: String) -> Bool? { take(key).map { $0 == "true" } }
    func target(count: Int = 1) throws -> String {
        guard positionals.count == count else { throw invalid("Expected \(count) positional argument(s)") }
        return positionals[0]
    }
    func finish(_ count: ClosedRange<Int> = 0...Int.max) throws {
        guard count.contains(positionals.count) else { throw invalid("Unexpected positional arguments") }
        if let key = values.keys.sorted().first { throw invalid("Unexpected option --\(key)") }
    }
}
