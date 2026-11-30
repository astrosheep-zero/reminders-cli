import Foundation
import Testing
import ReminderCore
import ReminderKitShim
@testable import ReminderNative

private final class ImageIdentity: NSObject {
    @objc let uuid = NSUUID()
}

private final class OfflineImage: NSObject {
    @objc let objectID = ImageIdentity()
    @objc var fileURL: NSURL? = NSURL(fileURLWithPath: "/offline/attachment.png")
    @objc let uti = "public.png"
    @objc let width = 1
    @objc let height = 1
    @objc var fileSize = 3
}

private final class ImageAttachments: NSObject {
    @objc let urlAttachments: [NSObject] = []
    @objc let imageAttachments: [OfflineImage]
    init(_ images: [OfflineImage]) {
        imageAttachments = images
        super.init()
    }
}

private final class ImageReminder: NSObject {
    @objc let objectID = ImageIdentity()
    @objc let listID = ImageIdentity()
    @objc let titleAsString = "Offline image"
    @objc let isCompleted = false
    @objc let isUrgentStateEnabledForCurrentUser = false
    @objc let flagged = 0
    @objc let priority = 0
    @objc let attachmentContext: ImageAttachments
    @objc let parentReminderID: ImageIdentity? = nil
    @objc let subtaskContext: NSObject? = nil
    @objc let notesAsString: String? = nil
    @objc let dueDateComponents: NSDateComponents? = nil
    @objc let startDateComponents: NSDateComponents? = nil
    @objc let completionDate: NSDate? = nil
    @objc let creationDate: NSDate? = nil
    @objc let lastModifiedDate: NSDate? = nil
    @objc let hashtags: [NSObject] = []
    @objc let recurrenceRules: [NSObject] = []
    @objc let alarms: [NSObject] = []
    @objc let contactHandles: NSObject? = nil
    @objc let assignmentContext: NSObject? = nil
    @objc let dueDateDeltaAlertContext: NSObject? = nil
    init(_ context: ImageAttachments) {
        attachmentContext = context
        super.init()
    }
}

private final class ImageReadBridge: RNBridge {
    let row = ImageReminder(ImageAttachments([OfflineImage(), OfflineImage()]))
    var fileFailure: NSError?
    var reads = 0

    @objc(rawReminder:concealed:)
    func rawReminder(_ id: String, concealed: Bool) -> ImageReminder? { concealed ? nil : row }

    @objc(sectionIDForReminder:)
    func sectionID(for reminder: ImageReminder) -> String? { nil }

    @objc(positionForReminder:)
    func position(for reminder: ImageReminder) -> NSDictionary? { nil }

    @objc(readImageAtURL:error:)
    func readImage(_ url: NSURL, error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> NSData? {
        reads += 1
        error?.pointee = fileFailure
        return fileFailure == nil ? Data([1, 2, 3]) as NSData : nil
    }
}

struct NativeImageReadTests {
    private let bridge = ImageReadBridge()
    private var images: [OfflineImage] { bridge.row.attachmentContext.imageAttachments }
    private var image: OfflineImage { images[0] }
    private var sibling: OfflineImage { images[1] }
    private var reminderID: String { bridge.row.objectID.uuid.uuidString }
    private var backend: NativeReminderBackend {
        NativeReminderBackend(openBridge: { bridge }, permission: { "fullAccess" })
    }
    private func readImage(_ target: OfflineImage? = nil) throws -> ImageInput {
        try backend.image(reminderID: reminderID, imageID: (target ?? image).objectID.uuid.uuidString)
    }
    private func cocoaError(_ code: CocoaError.Code, underlying: Int32? = nil) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: code.rawValue, userInfo: underlying.map {
            [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int($0))]
        })
    }
    private func failure(_ code: ErrorCode, includes parts: [String]) throws -> Failure {
        let failure = try #require(throws: Failure.self) { _ = try readImage() }
        #expect(failure.code == code)
        for part in parts { #expect(failure.message.contains(part)) }
        return failure
    }

    @Test func explicitReadPermissionNamesWorkerAndShowsFullDiskAccessShortcut() throws {
        let target = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundlePath : ProcessInfo.processInfo.arguments[0]
        for (error, diagnostic) in [
            (cocoaError(.fileReadNoPermission, underlying: EPERM), "NSCocoaErrorDomain/257, errno=\(EPERM)"),
            (cocoaError(.fileReadNoPermission), "NSCocoaErrorDomain/257"),
            (NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)), "NSPOSIXErrorDomain/\(EPERM), errno=\(EPERM)"),
            (cocoaError(.fileReadUnknown, underlying: EACCES), "NSCocoaErrorDomain/256, errno=\(EACCES)")
        ] {
            bridge.fileFailure = error
            _ = try failure(.permission, includes: [diagnostic, target, "worker disclaims caller TCC responsibility",
                "System Settings > Privacy & Security > Full Disk Access",
                #"open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles""#])
        }
    }

    @Test func explicitReadMissingFileOnlySuggestsDownloading() throws {
        for (error, diagnostic) in [
            (cocoaError(.fileReadNoSuchFile, underlying: ENOENT), "NSCocoaErrorDomain/260, errno=\(ENOENT)"),
            (cocoaError(.fileReadNoSuchFile), "NSCocoaErrorDomain/260"),
            (NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)), "NSPOSIXErrorDomain/\(ENOENT), errno=\(ENOENT)")
        ] {
            bridge.fileFailure = error
            let failure = try failure(.notFound, includes: [diagnostic, "attachment.png", "not present on local disk", "iCloud"])
            #expect(!failure.message.contains("Full Disk Access"))
        }
    }

    @Test func explicitReadWithoutLocalURLDoesNotOpenAFile() throws {
        image.fileURL = nil
        let failure = try failure(.notFound, includes: ["no local file URL", "iCloud", "Open Reminders"])
        #expect(!failure.message.contains("Full Disk Access"))
        #expect(bridge.reads == 0)
    }

    @Test func ordinaryReadSynthesizesFileNameForUndownloadedImage() throws {
        image.fileURL = nil
        let reminder = try #require(try backend.reminder(id: reminderID))
        let name = try #require(reminder.images.first)
        #expect(name.fileName == image.objectID.uuid.uuidString + ".png")
        #expect(name.fileName.isEmpty == false)
        #expect(name.contentType == "public.png")
        #expect(bridge.reads == 0)
    }

    @Test func siblingUndownloadedOrOversizedImageDoesNotBlockTargetExport() throws {
        for prepare in [
            { self.image.fileURL = nil },
            { self.image.fileURL = NSURL(fileURLWithPath: "/offline/oversized.png"); self.image.fileSize = 17 * 1024 * 1024 }
        ] {
            prepare()
            bridge.reads = 0
            _ = try backend.reminder(id: reminderID)
            let input = try readImage(sibling)
            #expect(input.bytes == Data([1, 2, 3]))
            #expect(input.fileName == "attachment.png")
            #expect(bridge.reads == 1)
        }
    }

    @Test func otherFileReadErrorsRemainBackendFailuresAndMetadataDoesNotReadBytes() throws {
        bridge.fileFailure = cocoaError(.fileReadUnknown)
        let reminder = try #require(try backend.reminder(id: reminderID))
        #expect(reminder.images.map(\.fileName) == ["attachment.png", "attachment.png"])
        #expect(bridge.reads == 0)
        _ = try failure(.backend, includes: ["Read native image attachment", "NSCocoaErrorDomain/256"])
        bridge.fileFailure = nil
        #expect(try readImage().bytes == Data([1, 2, 3]))
        #expect(bridge.reads == 2)
    }
}
