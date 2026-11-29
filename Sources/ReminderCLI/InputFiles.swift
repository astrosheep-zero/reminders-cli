import Darwin
import Foundation
import ImageIO
import ReminderCore
import ReminderRuntime
import UniformTypeIdentifiers

private let inputByteLimit = 16 * 1024 * 1024

func readBounded(_ path: String?, stdin: FileHandle = .standardInput, label: String, limit: Int = inputByteLimit) throws -> Data {
    let handle: FileHandle
    if let path {
        try Validation.name(path)
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Failure(.io, "Cannot open \(label): \(String(cString: strerror(errno)))") }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Failure(.io, "Cannot inspect \(label)") }
        guard info.st_mode & S_IFMT == S_IFREG else { throw invalid("\(label) must be a regular file") }
        guard info.st_size <= limit else { throw invalid("\(label) exceeds 16 MiB") }
    } else { handle = stdin }
    var data = Data()
    while let bytes = try handle.read(upToCount: min(limit - data.count + 1, 64 * 1024)), !bytes.isEmpty {
        data.append(bytes)
        guard data.count <= limit else { throw invalid("\(label) exceeds 16 MiB") }
    }
    return data
}

final class AttachmentBudget {
    private var remaining = inputByteLimit
    private let types: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/heif", "image/tiff", "image/bmp"]

    func load(_ paths: [String], copies: Int) throws -> [ImageInput] {
        try paths.map { path in
            let url = URL(fileURLWithPath: path)
            let bytes = try readBounded(path, label: "Total image input", limit: remaining / copies)
            remaining -= bytes.count * copies
            let extensionType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            func detect() -> String? {
                CGImageSourceCreateWithData(bytes as CFData, nil).flatMap(CGImageSourceGetType)
                    .flatMap { UTType($0 as String)?.preferredMIMEType }
            }
            guard !bytes.isEmpty, let type = extensionType.flatMap({ types.contains($0) ? $0 : nil }) ?? detect(), types.contains(type) else {
                throw invalid("Unknown or empty image: \(path)")
            }
            return ImageInput(fileName: url.lastPathComponent, contentType: type, bytes: bytes)
        }
    }
}

enum BatchValue: Decodable {
    case bool(Bool), int(Int), double(Double), string(String), strings([String]), ints([Int])

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? value.decode(Int.self) { self = .int(number) }
        else if let number = try? value.decode(Double.self) { self = .double(number) }
        else if let text = try? value.decode(String.self) { self = .string(text) }
        else if let strings = try? value.decode([String].self) { self = .strings(strings) }
        else if let ints = try? value.decode([Int].self) { self = .ints(ints) }
        else { throw DecodingError.typeMismatch(Self.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected scalar or string/integer array")) }
    }
    var string: String? { if case .string(let text) = self { text } else { nil } }
    var integer: Int? { if case .int(let number) = self { number } else { string.flatMap(Int.init) } }
    var decimal: Double? {
        switch self {
        case .double(let number): number
        case .int(let number): Double(number)
        default: string.flatMap(Double.init)
        }
    }
}

extension CLIParser {
    static func batchCommands(_ data: Data) throws -> [Command] {
        guard String(data: data, encoding: .utf8) != nil,
              let entries = try? JSONDecoder().decode([[String: BatchValue]].self, from: data) else {
            throw invalid("Batch input must be a UTF-8 JSON array of flat operation objects")
        }
        guard jsonMemberCount(data) == entries.reduce(0, { $0 + $1.count }) else { throw invalid("Duplicate batch object key") }
        let attachments = AttachmentBudget()
        return try entries.enumerated().map { index, entry in
            do { return try batchCommand(entry, attachments: attachments) }
            catch let failure as Failure { throw Failure(failure.code, "Batch item \(index): \(failure.message)") }
        }
    }

    private static func batchCommand(_ entry: [String: BatchValue], attachments: AttachmentBudget) throws -> Command {
        var fields = entry
        guard let op = fields.removeValue(forKey: "op")?.string, CLIHelp.contains(op) else { throw invalid("Expected a known op") }
        let keys: [String]
        // Each JSON object is one command. Fields not used as positionals use CLI flag names.
        switch op {
        case "add": keys = ["title"]
        case "image": keys = ["id", "image-id"]
        case "find", "deleted", "catalog", "lists", "sections", "groups", "tags", "smart-lists", "templates": keys = []
        case "tags edit", "tags delete": keys = [fields["tag"] == nil ? "id" : "tag"]
        case let op where op.hasSuffix(" add"): keys = ["name"]
        default: keys = ["id"]
        }
        let positionals = try keys.map { key in
            guard let value = fields.removeValue(forKey: key)?.string else { throw invalid("\(key) is required as text") }
            return value
        }
        var arguments = try Arguments(positionals: positionals)
        for flag in fields.keys.sorted() { try arguments.insert(flag, fields[flag]!) }
        return try commands(op, &arguments, attachments: attachments)[0]
    }
}
