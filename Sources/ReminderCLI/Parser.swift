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
            let path = try input.take("file")
            try input.finish(0...0)
            let commands = try batchCommands(readBounded(path, stdin: stdin, label: "Batch input"))
            if !wantsJSON, commands.contains(where: { if case .image = $0 { true } else { false } }) {
                throw invalid("A batch containing image requires --json; use standalone image for --out")
            }
            request = .worker(.operations(commands, batchMode: true, display: !wantsJSON))
        default:
            out = name == "image" ? try input.take("out") : nil
            if let out { try Validation.name(out) }
            else if name == "image", !wantsJSON { throw invalid("Use image --out <path> or --json") }
            request = .worker(.operations(try commands(name, &input, attachments: AttachmentBudget()), batchMode: false, display: !wantsJSON))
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
                    let draft = try patch.draft(title: title)
                    try Validation.fields(draft.fields, images: draft.images, listRequired: false)
                    return .create(draft)
                }
            } else if name == "show" {
                let subtasks = try a.bool("subtasks") ?? false
                result = ids.map { Command.show($0, includeSubtasks: subtasks) }
            } else if name == "restore" {
                let list = try a.take("list")
                result = ids.map { .restore(id: $0, list: list) }
            } else {
                let version = try a.version()
                guard version == nil || ids.count == 1 else { throw invalid("--expect-version requires one target") }
                result = ids.map { id in
                    name == "delete" ? .delete(id: id, version: version) : .complete(id: id, version: version, completed: name == "done")
                }
            }
        case "edit":
            guard !ids.isEmpty else { throw invalid("edit needs at least one target") }
            let version = try a.version()
            let patch = try a.reminderPatch(attachments: attachments, targets: ids.count, edit: true)
            guard version == nil || ids.count == 1 else { throw invalid("--expect-version requires one target") }
            guard ids.count == 1 || patch.position == .absent else {
                throw invalid("Ordering options (--first, --last, --before, --after) require one target on edit")
            }
            guard ids.count == 1 || patch.removeImageIDs.isEmpty else { throw invalid("--remove-image requires one target on edit") }
            result = ids.map { .update(id: $0, version: version, patch: patch) }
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
    private var values: [String: [BatchValue]] = [:]
    private static let switches: Set<String> = ["flagged", "urgent", "completed", "pinned", "repeating", "has-location", "has-due", "include-completed", "yes", "first", "last",
        "has-section", "has-assignee", "has-parent", "has-children", "subtasks", "reverse", "today", "overdue"]
    static func key(_ flag: String) -> String {
        ["tags": "tag", "exclude-tags": "exclude-tag", "alerts": "alert", "priorities": "priority", "lists": "list",
         "add-tags": "add-tag", "remove-tags": "remove-tag",
         "no-location": "has-location", "no-due": "has-due", "no-completed": "completed", "no-flagged": "flagged",
         "no-urgent": "urgent", "no-pinned": "pinned", "no-repeating": "repeating",
         "assignees": "assignee", "no-section": "has-section", "no-assignee": "has-assignee", "unassigned": "has-assignee",
         "no-parent": "has-parent", "top-level": "has-parent", "no-children": "has-children", "include-subtasks": "subtasks",
         "no-reverse": "reverse"][flag] ?? flag
    }
    mutating func insert(_ flag: String, _ value: BatchValue) throws {
        let key = Self.key(flag), negative = flag.hasPrefix("no-") || flag == "unassigned" || flag == "top-level"
        if Self.switches.contains(key) {
            guard case .bool(let enabled) = value, !negative || enabled else { throw invalid("Invalid boolean for --\(flag)") }
            values[key, default: []].append(.bool(!negative && enabled))
        } else {
            values[key, default: []].append(value)
        }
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
            if Self.switches.contains(Self.key(flag)) {
                guard parts.count == 1 else { throw invalid("Invalid switch \(token)") }
                try insert(flag, .bool(true))
            } else {
                guard let value = parts.count == 2 ? String(parts[1]) : args.popFirst(), !value.hasPrefix("--") || parts.count == 2 else {
                    throw invalid("Missing value for --\(flag)")
                }
                try insert(flag, .string(value))
            }
        }
        try positionals.forEach(Validation.name)
    }

    private mutating func scalar<T>(_ key: String, _ parse: (BatchValue) -> T?) throws -> T? {
        guard let items = values.removeValue(forKey: key) else { return nil }
        guard items.count == 1 else { throw invalid("Duplicate or conflicting --\(key)") }
        guard let value = parse(items[0]) else { throw invalid("Invalid --\(key)") }
        return value
    }
    mutating func take(_ key: String) throws -> String? { try typed(key, { $0 }) }
    mutating func typed<T>(_ key: String, _ parse: (String) -> T?) throws -> T? {
        try scalar(key) { $0.string.flatMap(parse) }
    }
    mutating func int(_ key: String) throws -> Int? { try scalar(key, \.integer) }
    mutating func decimal(_ key: String) throws -> Double? { try scalar(key, \.decimal) }
    mutating func bool(_ key: String) throws -> Bool? { try scalar(key) { if case .bool(let value) = $0 { value } else { nil } } }
    mutating func require(_ key: String) throws -> String {
        guard let value = try take(key) else { throw invalid("--\(key) is required") }
        try Validation.name(value)
        return value
    }
    mutating func version() throws -> String? {
        guard let value = try take("expect-version") else { return nil }
        guard !value.isEmpty else { throw invalid("--expect-version must not be empty") }
        return value
    }
    mutating func many(_ key: String) throws -> [String] {
        try (values.removeValue(forKey: key) ?? []).flatMap { item in
            if case .strings(let strings) = item, !strings.isEmpty, !strings.contains("") { return strings }
            if let text = item.string, !text.isEmpty { return [text] }
            throw invalid("Expected non-empty text in --\(key)")
        }
    }
    mutating func csv(_ key: String) throws -> [String] {
        let parts = try many(key).flatMap { $0.components(separatedBy: ",") }
        guard !parts.contains("") else { throw invalid("Empty item in --\(key)") }
        return parts
    }
    mutating func csvIntegers(_ key: String) throws -> [Int] {
        if let items = values[key], items.count == 1, case .ints(let ints) = items[0], !ints.isEmpty {
            values.removeValue(forKey: key)
            return ints
        }
        return try csv(key).map {
            guard let n = Int($0) else { throw invalid("Invalid --\(key): \($0)") }
            return n
        }
    }
    func target(count: Int = 1) throws -> String {
        guard positionals.count == count else { throw invalid("Expected \(count) positional argument(s)") }
        return positionals[0]
    }
    func finish(_ count: ClosedRange<Int> = 0...Int.max) throws {
        guard count.contains(positionals.count) else { throw invalid("Unexpected positional arguments") }
        if let key = values.keys.sorted().first { throw invalid("Unexpected option --\(key)") }
    }
}
