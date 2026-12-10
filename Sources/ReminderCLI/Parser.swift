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

/// Guessed command names are the most common agent mistake; each maps to the command that does the job.
enum CommandHint {
    private static let answers: [String: [String]] = [
        "'reminder lists' (or 'reminder find --list <name>')": ["list", "ls"],
        "'reminder add <title>...'": ["create", "new"],
        "'reminder done <id|title>...'": ["complete", "check", "finish"],
        "'reminder undo <id|title>...'": ["uncomplete", "reopen"],
        "'reminder delete <id|title>...'": ["rm", "remove", "del"],
        "'reminder edit <id|title>...'": ["update", "modify", "set"],
        "'reminder find [text] [options]'": ["search", "query", "tasks", "reminders"],
        "'reminder find --today'": ["today"], "'reminder find --overdue'": ["overdue"],
        "'reminder show <id|title>...'": ["get", "view", "inspect", "read", "info"],
    ]
    private static let guesses: [String: String] = Dictionary(uniqueKeysWithValues: answers.flatMap { answer, names in
        names.map { ($0, answer) }
    })
    static func command(_ name: String) -> Failure {
        invalid("Unknown command '\(name)'. " + (guesses[name].map { "Did you mean \($0)?" } ?? "Run 'reminder --help'."))
    }
    /// `help` topics and dispatch share this, so a guessed subcommand reports the same next step either way.
    static func topic(_ name: String) -> Failure {
        let parts = name.split(separator: " ").map(String.init)
        return parts.count == 2 && Arguments.containerFamilies.contains(parts[0]) ? Arguments.containerHint(parts[0], parts[1]) : command(name)
    }
}

enum CLIParser {
    static func parse(_ arguments: [String]) throws -> Invocation {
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
            guard topic.isEmpty || CLIHelp.contains(topic) else { throw CommandHint.topic(topic) }
            return Invocation(request: .help(topic.isEmpty ? nil : topic), json: wantsJSON)
        }
        var input = try Arguments(args), out: String?
        let request: Invocation.Request
        switch name {
        case "-V", "--version", "version": request = .version
        case "setup": request = .worker(.setup)
        case "doctor": request = .worker(.doctor)
        default:
            out = name == "image" ? try input.take("out") : nil
            if let out { try Validation.name(out) }
            else if name == "image", !wantsJSON { throw invalid("Use image --out <path> or --json") }
            request = .worker(.operations(try commands(name, &input, attachments: AttachmentBudget()), display: !wantsJSON))
            return Invocation(request: request, json: wantsJSON, imageOut: out)
        }
        try input.finish(0...0, name)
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
            guard !ids.isEmpty else { throw invalid(name == "add" ? "add needs a title" : "\(name) needs at least one target") }
            if name == "add" {
                let patch = try a.reminderPatch(attachments: attachments, targets: ids.count, edit: false, command: name)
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
                result = ids.map { id in
                    name == "delete" ? .delete(id: id) : .complete(id: id, completed: name == "done")
                }
            }
        case "edit":
            guard !ids.isEmpty else { throw invalid("edit needs at least one target") }
            let patch = try a.reminderPatch(attachments: attachments, targets: ids.count, edit: true, command: name)
            guard ids.count == 1 || patch.position == .absent else {
                throw invalid("Ordering options (--first, --last, --before, --after) require one target on edit")
            }
            guard ids.count == 1 || patch.removeImageIDs.isEmpty else { throw invalid("--remove-image requires one target on edit") }
            result = ids.map { .update(id: $0, patch: patch) }
        case "image": result = [try .image(reminderID: a.target(count: 2), imageID: ids[1])]
        case "deleted", "catalog":
            try a.finish(0...0, name)
            return [name == "deleted" ? .deleted : .catalog(.all)]
        default: result = [try a.container(name)]
        }
        try a.finish(0...Int.max, name)
        return result
    }
}

struct Arguments {
    private enum Option: Equatable { case flag(Bool), text(String) }
    private(set) var positionals: [String]
    private var values: [String: [Option]] = [:]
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
    private static let negations: [String: String] = [
        "flagged": "--no-flagged", "urgent": "--no-urgent", "completed": "--no-completed", "pinned": "--no-pinned",
        "repeating": "--no-repeating", "has-location": "--no-location", "has-due": "--no-due", "has-section": "--no-section",
        "has-assignee": "--unassigned or --no-assignee", "has-parent": "--top-level or --no-parent",
        "has-children": "--no-children", "reverse": "--no-reverse",
    ]
    private static let optionFixes: [String: String] = [
        "listID": "--list", "list-id": "--list", "parentID": "--parent", "parent-id": "--parent",
        "sectionID": "--section", "section-id": "--section", "assigneeID": "--assignee", "assignee-id": "--assignee",
        "recurrence": "--repeat", "until": "--repeat", "every": "--repeat", "count": "--repeat",
        "weekdays": "--repeat", "month-days": "--repeat", "months": "--repeat",
        "note": "--notes", "body": "--notes", "description": "--notes",
    ]
    /// `=value` on a switch is a common habit from JSON-ish callers; name the working spelling.
    private static func switchValue(_ flag: String) -> String {
        "Boolean switches take no =value; " + (negations[key(flag)].map { "pass \($0) instead of --\(key(flag))=false." }
            ?? "omit --\(key(flag)) to leave it off.")
    }
    private static func optionFix(_ key: String, _ command: String?) -> String? {
        switch (command, key) {
        case ("add", "name"), ("edit", "name"): "--title"
        case ("add", "add-tag"), ("add", "remove-tag"): "--tag"
        case (let command?, "title") where command.hasSuffix(" edit") || command == "templates use": "--name"
        default: optionFixes[key]
        }
    }
    private static func unknownOption(_ key: String, _ command: String?) -> Failure {
        invalid("Unknown option --\(key)." + (optionFix(key, command).map { " Use \($0)." } ?? "")
            + " Run '\(command.map { "reminder \($0)" } ?? "reminder") --help'.")
    }
    private mutating func insert(_ flag: String, _ value: Option) throws {
        let key = Self.key(flag), negative = flag.hasPrefix("no-") || flag == "unassigned" || flag == "top-level"
        if Self.switches.contains(key) {
            guard case .flag = value else { throw invalid("Invalid boolean for --\(flag)") }
            values[key, default: []].append(.flag(!negative))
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
                guard parts.count == 1 else { throw invalid(Self.switchValue(flag)) }
                try insert(flag, .flag(true))
            } else {
                guard let value = parts.count == 2 ? String(parts[1]) : args.popFirst(), !value.hasPrefix("--") || parts.count == 2 else {
                    throw invalid("Missing value for --\(flag)")
                }
                try insert(flag, .text(value))
            }
        }
        try positionals.forEach(Validation.name)
    }

    private mutating func scalar<T>(_ key: String, _ parse: (Option) -> T?) throws -> T? {
        guard let items = values.removeValue(forKey: key) else { return nil }
        guard items.count == 1 else { throw invalid("Duplicate or conflicting --\(key)") }
        guard let value = parse(items[0]) else { throw invalid("Invalid --\(key)") }
        return value
    }
    mutating func take(_ key: String) throws -> String? { try typed(key, { $0 }) }
    mutating func typed<T>(_ key: String, _ parse: (String) -> T?) throws -> T? {
        try scalar(key) { if case .text(let text) = $0 { parse(text) } else { nil } }
    }
    mutating func int(_ key: String) throws -> Int? { try typed(key, Int.init) }
    mutating func choice<T: CaseIterable & RawRepresentable>(_ key: String, _: T.Type) throws -> T? where T.RawValue == String {
        guard let raw = try take(key) else { return nil }
        guard let value = T(rawValue: raw) else { throw invalid("Invalid --\(key) '\(raw)'. Expected one of: \(T.choices).") }
        return value
    }
    mutating func choice<T>(_ key: String, _ options: [String: T]) throws -> T? {
        guard let raw = try take(key) else { return nil }
        guard let value = options[raw] else {
            throw invalid("Invalid --\(key) '\(raw)'. Expected one of: \(options.keys.sorted().joined(separator: ", ")).")
        }
        return value
    }
    mutating func decimal(_ key: String) throws -> Double? { try typed(key, Double.init) }
    mutating func bool(_ key: String) throws -> Bool? { try scalar(key) { if case .flag(let value) = $0 { value } else { nil } } }
    mutating func require(_ key: String) throws -> String {
        guard let value = try take(key) else { throw invalid("--\(key) is required") }
        try Validation.name(value)
        return value
    }
    mutating func many(_ key: String) throws -> [String] {
        try (values.removeValue(forKey: key) ?? []).map { item in
            guard case .text(let text) = item, !text.isEmpty else { throw invalid("Expected non-empty text in --\(key)") }
            return text
        }
    }
    mutating func csv(_ key: String) throws -> [String] {
        let parts = try many(key).flatMap { $0.components(separatedBy: ",") }
        guard !parts.contains("") else { throw invalid("Empty item in --\(key)") }
        return parts
    }
    mutating func csvIntegers(_ key: String) throws -> [Int] {
        try csv(key).map {
            guard let n = Int($0) else { throw invalid("Invalid --\(key): \($0)") }
            return n
        }
    }
    func target(count: Int = 1) throws -> String {
        guard positionals.count == count else { throw invalid("Expected \(count) positional argument(s)") }
        return positionals[0]
    }
    /// Emptiness checks ("edit requires a change") run before `finish`; surface a stray flag first.
    func noUnknownOptions(_ command: String? = nil) throws {
        if let key = values.keys.sorted().first { throw Self.unknownOption(key, command) }
    }
    func finish(_ count: ClosedRange<Int> = 0...Int.max, _ command: String? = nil) throws {
        guard count.contains(positionals.count) else { throw invalid("Unexpected positional arguments") }
        if let key = values.keys.sorted().first { throw Self.unknownOption(key, command) }
    }
}
