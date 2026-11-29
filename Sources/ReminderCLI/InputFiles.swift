import CoreFoundation
import Darwin
import Foundation
import ImageIO
import ReminderCore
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

extension CLIParser {
    static func batchCommands(_ data: Data) throws -> [Command] {
        guard String(data: data, encoding: .utf8) != nil,
              let entries = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            throw invalid("Batch input must be a UTF-8 JSON array of operation objects")
        }
        let attachments = AttachmentBudget()
        return try entries.enumerated().map { index, entry in
            do { return try batchCommand(entry, attachments: attachments) }
            catch let failure as Failure { throw Failure(failure.code, "Batch item \(index): \(failure.message)") }
        }
    }

    private static func batchCommand(_ entry: [String: Any], attachments: AttachmentBudget) throws -> Command {
        var fields = entry
        guard let op = fields.removeValue(forKey: "op") as? String, CLIHelp.contains(op) else { throw invalid("Expected a known op") }
        let keys: [String]
        // Each JSON object is one command. Fields not used as positionals use CLI flag names.
        switch op {
        case "add": keys = ["title"]
        case "image": keys = ["id", "image-id"]
        case "find", "deleted", "catalog", "lists", "sections", "groups", "tags", "smart-lists", "templates": keys = []
        case "groups rename", "tags rename": keys = ["id", "new-name"]
        case let op where op.hasSuffix(" add"): keys = ["name"]
        default: keys = ["id"]
        }
        let positionals = try keys.map { key in
            guard let value = fields.removeValue(forKey: key) as? String else { throw invalid("\(key) is required") }
            return value
        }
        var arguments = try Arguments(positionals: positionals)
        let numeric: Set<String> = ["limit", "offset", "lat", "lon", "radius", "every", "count"]
        for (flag, value) in fields.sorted(by: { $0.key < $1.key }) {
            let key = Arguments.key(flag)
            let items: [String]
            if key == "filters", let filters = value as? [[String: Any]] {
                items = [String(decoding: try JSONSerialization.data(withJSONObject: filters), as: UTF8.self)]
            } else if Arguments.switches.contains(key) {
                guard flag == key, let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                    throw invalid("\(key) expects a boolean")
                }
                items = [number.boolValue ? "true" : "false"]
            } else if let text = value as? String { items = [text] }
            else if let list = value as? [String], !list.isEmpty, Arguments.multi.contains(key) || key == "weekdays" {
                items = list
            } else if let list = value as? [NSNumber], !list.isEmpty, ["month-days", "months"].contains(key),
                      list.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() }) {
                items = [list.map(\.stringValue).joined(separator: ",")]
            } else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), numeric.contains(key) {
                items = [number.stringValue]
            } else { throw invalid("Invalid value for \(flag)") }
            try arguments.insert(key, items)
        }
        return try commands(op, &arguments, attachments: attachments)[0]
    }
}
