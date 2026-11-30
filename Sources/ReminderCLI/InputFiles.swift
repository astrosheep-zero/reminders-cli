import Darwin
import Foundation
import ImageIO
import ReminderCore
import ReminderRuntime
import UniformTypeIdentifiers

private let inputByteLimit = 16 * 1024 * 1024

func readBounded(_ path: String, label: String, limit: Int = inputByteLimit) throws -> Data {
    try Validation.name(path)
    let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
    guard fd >= 0 else { throw Failure(.io, "Cannot open \(label): \(String(cString: strerror(errno)))") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0 else { throw Failure(.io, "Cannot inspect \(label)") }
    guard info.st_mode & S_IFMT == S_IFREG else { throw invalid("\(label) must be a regular file") }
    guard info.st_size <= limit else { throw invalid("\(label) exceeds 16 MiB") }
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
