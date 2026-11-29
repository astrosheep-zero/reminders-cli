import Foundation
import Testing
import ReminderCore
import ReminderKitShim
@testable import ReminderNative

/// Record the calls of the real RNBridge by substituting only the store and
/// request edges. The guard, order construction, selector sends and commit are real.
private final class SaveSection: NSObject {
    @objc let objectID: SaveSectionID?
    init(identified: Bool = true) { objectID = identified ? SaveSectionID() : nil }
    var uuid: String { objectID!.uuid.uuidString }
}

private final class SaveSectionID: NSObject {
    @objc let uuid = NSUUID()
}

private final class SaveSectionContext: NSObject {
    unowned let fixture: SectionSaveFixture
    init(_ fixture: SectionSaveFixture) { self.fixture = fixture }
    @objc var sectionsContextChangeItem: AnyObject {
        fixture.events.append("context")
        return fixture.orderingAvailable ? self : NSObject()
    }
    @objc func setUnsavedSectionIDsOrdering(_ order: [SaveSectionID]) {
        fixture.events.append("order")
        fixture.order = order
    }
    @objc func setShouldUpdateSectionsOrdering(_ update: Bool) {
        fixture.events.append("flag")
        fixture.update = update
    }
    @objc func setDisplayName(_ name: String) {
        fixture.events.append("rename")
        fixture.name = name
    }
}

private final class SectionSaveFixture: NSObject {
    let list = SaveSection(), a = SaveSection(), b = SaveSection(), c = SaveSection()
    var created = SaveSection()
    var orderingAvailable = true
    var saveAccepted = true
    var name: String?
    var events: [String] = []
    var order: [SaveSectionID] = []
    var update = false
    lazy var sections = [a, b, c]
    lazy var context = SaveSectionContext(self)

    @objc(fetchEligibleDefaultListsWithError:)
    func lists(_ error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> [SaveSection] {
        events.append("lists")
        return [list]
    }
    @objc(fetchListSectionsWithListObjectID:error:)
    func fetch(_ identifier: SaveSectionID, error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> [SaveSection] {
        events.append("fetch sections")
        #expect(identifier === list.objectID)
        return sections
    }
    @objc func updateList(_ list: SaveSection) -> SaveSectionContext {
        events.append("update list")
        #expect(list === self.list)
        return context
    }
    @objc func updateListSection(_ item: SaveSection) -> SaveSectionContext {
        events.append("update section")
        #expect(item === a)
        return context
    }
    @objc(addListSectionWithDisplayName:toListSectionContextChangeItem:)
    func add(_ name: String, context: AnyObject) -> SaveSection {
        events.append("add")
        if orderingAvailable { #expect(context === self.context) }
        self.name = name
        return created
    }
    @objc var trackedReminderChangeItems: NSDictionary {
        events.append("track")
        return [:]
    }
    @objc(saveSynchronouslyWithError:)
    func save(_ error: AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool {
        events.append("save")
        return saveAccepted
    }
}

private final class OrderedSectionBridge: RNBridge {
    let fixture = SectionSaveFixture()
    override init() {
        super.init()
        setValue(fixture, forKey: "_store")
    }
    @objc(request) func saveRequest() -> SectionSaveFixture {
        fixture.events.append("request")
        return fixture
    }
    func backend() -> NativeReminderBackend {
        NativeReminderBackend(openBridge: { self }, permission: { "fullAccess" })
    }
}

@Suite("Native section saves (no store)")
struct NativeSectionSaveTests {
    @Test(arguments: [false, true]) func orderedCreateUsesOneContextAndOneSave(after: Bool) throws {
        let bridge = OrderedSectionBridge(), f = bridge.fixture
        let result = try bridge.backend().section(.create(list: f.list.uuid, name: "New", position: after ? .after(f.b.uuid) : .before(f.b.uuid.lowercased())))
        #expect(result.affectedIDs == [f.created.uuid])
        #expect(f.name == "New")
        #expect(f.events == ["request", "lists", "fetch sections", "update list", "context", "add", "order", "flag", "track", "save", "track"])
        let expected = after ? [f.a, f.b, f.created, f.c] : [f.a, f.created, f.b, f.c]
        #expect(f.order == expected.compactMap(\.objectID))
        #expect(f.update)
    }

    @Test func unorderedCreateDoesNotFetchSectionsOrSendOrderingSelectors() throws {
        let bridge = OrderedSectionBridge(), f = bridge.fixture
        f.orderingAvailable = false
        #expect(try bridge.backend().section(.create(list: f.list.uuid, name: "New")).affectedIDs == [f.created.uuid])
        #expect(f.events == ["request", "lists", "update list", "context", "add", "track", "save", "track"])
    }

    @Test func renameAndMoveReuseTheSameOrderingAndSavePath() throws {
        let bridge = OrderedSectionBridge(), f = bridge.fixture
        let patch = SectionPatch(name: "Renamed", position: .after(f.c.uuid))
        #expect(try bridge.backend().section(.update(list: f.list.uuid, section: f.a.uuid, patch: patch)).affectedIDs == [f.a.uuid])
        #expect(f.name == "Renamed")
        #expect(f.events == ["lists", "fetch sections", "request", "update section", "rename", "update list", "context", "order", "flag", "track", "save", "track"])
        #expect(f.order == [f.b, f.c, f.a].compactMap(\.objectID))
        #expect(f.update)
    }

    @Test func refusesMissingOrInvalidOrderingBeforeAnySave() {
        let bridge = OrderedSectionBridge(), f = bridge.fixture
        let position: [String: Any] = ["id": f.b.uuid, "after": true]
        func rejects(_ position: [String: Any], code: Int) {
            f.events = []
            let failure = #expect(throws: NSError.self) { try bridge.createSection("New", list: f.list.uuid, position: position) }
            #expect(failure?.domain == RNErrorDomain)
            #expect(failure?.code == code)
            #expect(!f.events.contains("flag"))
            #expect(!f.events.contains("save"))
        }
        rejects(["id": UUID().uuidString, "after": true], code: 3)
        rejects(["id": f.b.uuid, "after": "false"], code: 4)
        rejects(["id": f.created.uuid, "after": false], code: 4)
        f.sections.append(f.b)
        rejects(position, code: 2)
        f.sections.removeLast()
        f.orderingAvailable = false
        rejects(position, code: 1)
        f.orderingAvailable = true
        f.created = SaveSection(identified: false)
        rejects(position, code: 2)
    }

    @Test func failedSaveIsUnknownAndNeverRetried() {
        let bridge = OrderedSectionBridge(), f = bridge.fixture
        f.saveAccepted = false
        let failure = #expect(throws: Failure.self) {
            try bridge.backend().section(.create(list: f.list.uuid, name: "New", position: .after(f.a.uuid)))
        }
        #expect(failure?.code == .outcomeUnknown)
        #expect(f.events.suffix(4) == ["order", "flag", "track", "save"])
        #expect(f.events.filter { $0 == "save" }.count == 1)
    }
}
