import Foundation
import Darwin
import ReminderCore
import ReminderFacade

enum CLIRequest: Equatable {
    case version, help(String?), mcp
    case worker(WorkerRequest)
}
struct Invocation: Equatable {
    var request: CLIRequest
    var json: Bool
}

enum CLIParser {
    static let help = """
        reminder — macOS Reminders
        Usage: reminder COMMAND [ARGS] [OPTIONS] [--json]
        IDs or exact names; ambiguous names refuse. Use -- before dash-prefixed positional values.
        Commands: \(FacadeOperations.definitions.map(\.name).sorted().joined(separator: ", "))
          setup — explicitly request full Reminders access (only prompting command)
          mcp — official MCP stdio server; no setup tool or automatic permission prompt
        Global: --json, --help, --version. JSON tagged enums use kind/value, never Swift _0.
        Use 'reminder COMMAND --help [--json]' to inspect exact CLI options and JSON inputSchema.
        Exit: 0 ok; 1 input; 2 missing/ambiguous/conflict; 3 permission/sandbox;
              4 unsupported; 5 outcome unknown (DO NOT blindly retry); 6 backend/io/internal.
        """
    static let summaries = ["setup": "Explicitly request full Reminders access (only prompting command).",
                            "mcp": "Official MCP stdio server; no setup tool or automatic permission prompt."]
    static func parse(_ arguments: [String], readImage: (String) throws -> Data = readImage) throws -> Invocation {
        let end = arguments.firstIndex(of: "--") ?? arguments.count
        let head = arguments.prefix(end), json = head.contains("--json")
        var args = arguments.enumerated().filter { !($0.offset < end && ["--json", "--help"].contains($0.element)) }.map(\.element)
        // A leading --version is the global flag; inside a command it is that command's value option.
        if args.first == "version" || args.first == "--version" {
            guard args.count == 1 else { throw invalid("version takes no arguments") }
            return Invocation(request: .version, json: json)
        }
        if args.isEmpty || head.contains("--help") || args.first == "help" {
            let words = args.first == "help" ? Array(args.dropFirst()) : args
            return Invocation(request: .help(try topic(words)), json: json)
        }
        let special: [String: CLIRequest] = ["setup": .worker(.setup), "doctor": .worker(.doctor), "mcp": .mcp]
        var name = args.removeFirst()
        if let request = special[name] {
            guard args.isEmpty, name != "mcp" || !json else { throw invalid("\(name) takes no options") }
            return Invocation(request: request, json: json)
        }
        if let action = args.first, FacadeOperations.definitions.contains(where: { $0.name == name + " " + action }) { name += " " + args.removeFirst() }
        guard let spec = FacadeOperations.definitions.first(where: { $0.name == name }) else { throw invalid("Unknown command: \(name)") }
        var input: [String: JSONValue] = [:], seen: Set<String> = [], positional: [String] = [], literal = false
        var imagePath: String?, imageType: String?
        while !args.isEmpty {
            let arg = args.removeFirst()
            if arg == "--", !literal { literal = true; continue }
            if !literal, arg.hasPrefix("--") {
                let option = String(arg.dropFirst(2))
                guard let key = spec.options[option], seen.insert(key).inserted else { throw invalid("Unknown or duplicate option \(arg)") }
                if spec.isSwitch(key) { input[key] = .bool(true); continue }
                guard let text = args.first, !text.hasPrefix("--"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw invalid("Missing value for \(arg)") }
                args.removeFirst()
                if key == "image" { imagePath = text }
                else if key == "image-type" { imageType = text }
                else if option.hasSuffix("-json") {
                    let value: JSONValue
                    do { value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
                    catch { throw invalid("Malformed JSON for --\(option): \(error)") }
                    if key == "query" {
                        guard case .object(let fields) = value, Set(fields.keys).isDisjoint(with: seen) else { throw invalid("Invalid or duplicate query fields") }
                        seen.formUnion(fields.keys); input.merge(fields) { _, new in new }
                    } else { input[key] = value }
                }
                else if ["clear", "removeImageIDs"].contains(key) { input[key] = .array(text.split(separator: ",", omittingEmptySubsequences: false).map { .string(String($0)) }) }
                else if name == "find", ["limit", "offset"].contains(key) {
                    guard let count = Int(text) else { throw invalid("--\(option) must be an integer") }; input[key] = .number(Decimal(count))
                } else if name == "find", ["completed", "flagged", "urgent", "repeating", "hasLocation", "hasDueDate"].contains(key) {
                    guard text == "true" || text == "false" else { throw invalid("--\(option) must be true or false") }; input[key] = .bool(text == "true")
                } else { input[key] = .string(text) }
            } else { positional.append(arg) }
        }
        guard positional.count == spec.positional.count else { throw invalid("\(name) expects \(spec.positional.count) positional arguments") }
        for (key, value) in zip(spec.positional, positional) { input[key] = .string(value) }
        if let imagePath {
            guard let imageType, imageType.hasPrefix("image/") else { throw invalid("--image requires --image-type image/TYPE") }
            input["images"] = try Presentation.value([ImageInput(fileName: URL(fileURLWithPath: imagePath).lastPathComponent, contentType: imageType, bytes: readImage(imagePath))])
        } else if imageType != nil { throw invalid("--image-type requires --image") }
        return Invocation(request: .worker(try FacadeOperations.prepare(spec.toolName, arguments: input)), json: json)
    }
    static func topic(_ words: [String]) throws -> String? {
        guard !words.isEmpty else { return nil }
        let name = words.joined(separator: " ")
        if words.count == 1, summaries[words[0]] != nil || FacadeOperations.definitions.contains(where: { $0.name == words[0] }) { return words[0] }
        if words.count == 2, FacadeOperations.definitions.contains(where: { $0.name == name }) { return name }
        throw invalid("Unknown command: \(name)")
    }
    static func helpEnvelope(_ topic: String?) throws -> OutputEnvelope {
        guard let topic else { return OutputEnvelope(status: .ok, result: .object(["kind": .string("help"), "help": .string(help)])) }
        let spec = FacadeOperations.definitions.first { $0.name == topic }
        let options = spec?.options.keys.sorted().map { "--" + $0 }.joined(separator: " ") ?? ""
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let schema = try spec.map { ["Input JSON Schema:", String(decoding: try encoder.encode($0.inputSchema), as: UTF8.self)] } ?? []
        let lines = ["reminder " + ([topic] + (spec?.positional ?? [])).joined(separator: " "),
                     spec?.summary ?? summaries[topic]!, "Options: " + (options.isEmpty ? "(none)" : options)] + schema
        var result: [String: JSONValue] = ["kind": .string("help"), "command": .string(topic), "help": .string(lines.joined(separator: "\n"))]
        if let spec { result["inputSchema"] = spec.inputSchema; result["tool"] = .string(spec.toolName) }
        return OutputEnvelope(status: .ok, result: .object(result))
    }
    static func invalid(_ message: String) -> Failure { ReminderFacade.invalid(message) }
    static func readImage(_ path: String) throws -> Data {
        do {
            guard !path.contains("\0") else { throw invalid("Image path contains NUL") }
            let descriptor = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(handle.fileDescriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw invalid("Image input must be a regular file") }
            let data = try handle.read(upToCount: 16 * 1024 * 1024 + 1) ?? Data()
            guard !data.isEmpty, data.count <= 16 * 1024 * 1024 else { throw invalid("Image empty or larger than 16 MiB") }
            return data
        } catch let error as Failure { throw error }
        catch { throw Failure(.io, "Cannot read image: \(error.localizedDescription)") }
    }
}
