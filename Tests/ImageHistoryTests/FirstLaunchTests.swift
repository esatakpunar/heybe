import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class FirstLaunchTests: HistoryTestCase {
    private var folder: URL!
    private func makeFolder() throws { folder = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID())"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    private func app(_ parent: String, id: String = "test.heybe", mark: String) throws -> URL {
        let app = folder.appendingPathComponent(parent).appendingPathComponent("Heybe.app"), contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try mark.write(to: contents.appendingPathComponent("mark"), atomically: true, encoding: .utf8)
        return app
    }
    private func mark(_ app: URL) throws -> String { try String(contentsOf: app.appendingPathComponent("Contents/mark"), encoding: .utf8) }

    func testOnlyADownloadIsOfferedTheMove() {
        let home = URL(fileURLWithPath: "/homes/someone")
        for path in ["/Volumes/Heybe/Heybe.app", "/homes/someone/Downloads/Heybe.app", "/homes/someone/Desktop/x/Heybe.app", "/private/var/folders/a/T/AppTranslocation/1/d/Heybe.app"] {
            XCTAssertTrue(ApplicationsMove.isTemporary(URL(fileURLWithPath: path), home: home), path)
        }
        for path in ["/Applications/Heybe.app", "/homes/someone/Applications/Heybe.app", "/homes/someone/heybe/build/Heybe.app", "/homes/someone/Downloads/heybe"] {
            XCTAssertFalse(ApplicationsMove.isTemporary(URL(fileURLWithPath: path), home: home), path)
        }
    }
    func testMoveReplacesTheOldCopyAndDropsTheDownloadMark() throws {
        try makeFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let new = try app("download", mark: "new"), old = try app("Applications", mark: "old"), value = Array("0181;0;Safari;".utf8)
        let file = new.appendingPathComponent("Contents/mark")
        for url in [new, file] { XCTAssertEqual(setxattr(url.path, "com.apple.quarantine", value, value.count, 0, 0), 0) }
        var trashed = ""
        let moved = try ApplicationsMove.install(new, in: old.deletingLastPathComponent()) { trashed = try self.mark($0); try FileManager.default.removeItem(at: $0) }
        XCTAssertEqual(moved.path, old.path); XCTAssertEqual(try mark(moved), "new"); XCTAssertEqual(trashed, "old")
        for url in [moved, moved.appendingPathComponent("Contents/mark")] { XCTAssertEqual(getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0), -1) }
        XCTAssertEqual(try mark(new), "new"); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: old.deletingLastPathComponent().path), ["Heybe.app"])
    }
    func testAnotherAppWithTheSameNameIsKept() throws {
        try makeFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let new = try app("download", mark: "new"), other = try app("Applications", id: "someone.else", mark: "other")
        XCTAssertThrowsError(try ApplicationsMove.install(new, in: other.deletingLastPathComponent()) { _ in XCTFail("must not be trashed") })
        XCTAssertEqual(try mark(other), "other")
    }
    func testPermissionsAreOfferedOnceAndOnlyWhenMissing() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        var granted: Set<AppPermission> = [.accessibility, .screenRecording], asked = [AppPermission]()
        func model() -> PermissionsModel { PermissionsModel(isGranted: { granted.contains($0) }, request: { asked.append($0) }) }
        XCTAssertFalse(PermissionsWindow.shouldOffer(model(), defaults: f.defaults))
        granted = [.accessibility]
        XCTAssertTrue(PermissionsWindow.shouldOffer(model(), defaults: f.defaults)); XCTAssertFalse(PermissionsWindow.shouldOffer(model(), defaults: f.defaults))
        let model = model()
        XCTAssertTrue(asked.isEmpty, "nothing is asked for before the button"); XCTAssertFalse(model.mayNeedReopening)
        model.allow(.screenRecording); XCTAssertEqual(asked, [.screenRecording]); XCTAssertTrue(model.mayNeedReopening); XCTAssertTrue(model.mayHaveOldEntry)
        granted.insert(.screenRecording); model.refresh(); XCTAssertFalse(model.mayNeedReopening); XCTAssertFalse(model.mayHaveOldEntry); XCTAssertFalse(model.isMissingAny)
    }
}
