import AppKit
import Carbon
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

final class FavoritesTests: HistoryTestCase {
    @MainActor private func fixture(_ body: (SyntheticFixture) throws -> Void) throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; try body(f)
    }
    @MainActor func testPinnedClipboardSurvivesExpiryAndRestart() throws {
        try fixture { f in
            let line = f.line(), url = try f.image()
            let id = try XCTUnwrap(line.hang(url)); XCTAssertTrue(try line.togglePin(id))
            f.date.addTimeInterval(60 * 86400); line.setRetentionDays(1)
            XCTAssertEqual(line.items.count, 1); XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            let restart = f.line(); XCTAssertTrue(restart.items[0].pinned)
            XCTAssertFalse(try restart.togglePin(restart.items[0].id)); restart.prune()
            XCTAssertTrue(restart.items.isEmpty)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: f.folder.appendingPathComponent(".test-trash").path).count, 1)
        }
    }
    @MainActor func testExternalPinCreatesPrivateCopyAndPreservesOriginal() throws {
        try fixture { f in
            let original = try f.image(owned: false), bytes = try Data(contentsOf: original), line = f.line()
            let id = try XCTUnwrap(line.hang(original)); try line.togglePin(id)
            let copy = line.items[0].url
            XCTAssertFalse(copy == original); XCTAssertTrue(line.isInInbox(id))
            XCTAssertEqual(line.items[0].originalPath, original.path); XCTAssertEqual(try Data(contentsOf: copy), bytes)
            XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            f.date.addTimeInterval(90 * 86400); line.prune(); XCTAssertEqual(line.items.count, 1)
            line.trash(id)
            XCTAssertTrue(line.items.isEmpty); XCTAssertEqual(try Data(contentsOf: original), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        }
    }
    @MainActor func testSaveToDesktopKeepsTheLibraryFileOfAPinnedImage() throws {
        try fixture { f in
            let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox)
            let line = Line(defaults: f.defaults, inbox: f.inbox, library: store)
            let desktop = f.folder.appendingPathComponent("Desktop"); try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
            let id = try XCTUnwrap(line.hang(try f.image())); try store.toggleFavorite([id])
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let libraryFile = try XCTUnwrap(store.item(id)?.fileURL)
            line.saveToDesktop(id, desktop: desktop)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let onDesktop = try FileManager.default.contentsOfDirectory(at: desktop, includingPropertiesForKeys: nil)
            XCTAssertEqual(onDesktop.count, 1)
            let record = try XCTUnwrap(store.item(id)); XCTAssertTrue(record.favorite)
            XCTAssertEqual(record.fileURL, libraryFile)
            XCTAssertTrue(FileManager.default.fileExists(atPath: libraryFile.path))
            XCTAssertNotEqual(try XCTUnwrap(onDesktop.first).standardizedFileURL, libraryFile.standardizedFileURL)
        }
    }
    @MainActor func testOldMetadataAndCorruptFavoritesRecovery() throws {
        try fixture { f in
            let url = try f.image()
            let old: [[String: Any]] = [["path": url.path, "capturedAt": f.date.timeIntervalSinceReferenceDate]]
            f.defaults.set(try JSONSerialization.data(withJSONObject: old), forKey: "imageHistoryV1")
            let history = f.history(); XCTAssertFalse(history.entries[0].pinned)
            let copy = try history.files.makeFavoriteCopy(of: try f.image(owned: false))
            f.defaults.set(Data("invalid".utf8), forKey: "imageHistoryV1")
            f.date.addTimeInterval(90 * 86400)
            let recovered = f.history()
            XCTAssertTrue(recovered.entries.contains(where: { $0.url.path == copy.path && $0.pinned }))
        }
    }
    @MainActor func testSymlinkFavoriteIsRejectedAndOriginalKept() throws {
        try fixture { f in
            let url = try f.image(owned: false), link = f.folder.appendingPathComponent("link.png")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            let files = HistoryFiles(inbox: f.inbox, moveToTrash: fixtureTrash(f.folder))
            var rejected = false
            do { _ = try files.makeFavoriteCopy(of: link) } catch { rejected = true }
            XCTAssertTrue(rejected); XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }
    @MainActor func testFailedExpiryAndTrashKeepRecordForRetry() throws {
        try fixture { f in
            let url = try f.image(); var fail = true
            let history = ImageHistory(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: { source in
                if fail { throw HistoryFiles.Failure.unsafeFile }; return try fixtureTrash(f.folder)(source)
            })
            history.add(url); f.date.addTimeInterval(31 * 86400); history.prune()
            XCTAssertEqual(history.entries.count, 1); XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            fail = false; history.prune(); XCTAssertTrue(history.entries.isEmpty)
        }
    }
    @MainActor func testChangedFileBecomesSymlinkAndIsNeverTrashed() throws {
        try fixture { f in
            let line = f.line(), owned = try f.image(), original = try f.image(owned: false)
            let id = try XCTUnwrap(line.hang(owned))
            try FileManager.default.removeItem(at: owned); try FileManager.default.createSymbolicLink(at: owned, withDestinationURL: original)
            line.trash(id); XCTAssertTrue(line.items.isEmpty || line.notice != nil)
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
            XCTAssertTrue((try URL(fileURLWithPath: owned.path).resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == true)
        }
    }
    @MainActor func testExportCollisionsCancelMissingAndSourcesUnchanged() throws {
        try fixture { f in
            let first = try f.image(owned: false, name: "Same.png")
            let second = try f.image(), missing = f.folder.appendingPathComponent("missing.png")
            let folder = f.folder.appendingPathComponent("Export"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let existing = folder.appendingPathComponent("Same.png"); let marker = Data("keep".utf8); try marker.write(to: existing)
            let files = HistoryFiles(inbox: f.inbox, moveToTrash: fixtureTrash(f.folder)), bytes = try Data(contentsOf: first)
            let result = try files.export([(first, "Same.png"), (second, "Same.png"), (missing, "Same.png")], to: folder)
            XCTAssertEqual(result.copies.map(\.lastPathComponent), ["Same (2).png", "Same (3).png"])
            XCTAssertEqual(result.failed, [missing]); XCTAssertEqual(try Data(contentsOf: existing), marker)
            XCTAssertEqual(try Data(contentsOf: first), bytes); XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
            let sameFolder = try files.export([(first, first.lastPathComponent)], to: first.deletingLastPathComponent())
            XCTAssertEqual(sameFolder.copies[0].lastPathComponent, "Same (2).png")
        }
    }
    @MainActor func testShortcutValidationPersistenceAndNoDefaultInterception() throws {
        try fixture { f in
            let line = f.line(); XCTAssertNil(line.copyLatestShortcut)
            XCTAssertNil(KeyShortcut.capture(key(8, text: "c")))
            let custom = try XCTUnwrap(KeyShortcut.capture(key(8, flags: [.command, .shift], text: "c")))
            XCTAssertEqual(custom.title, "⇧⌘C"); line.saveCopyLatestShortcut(custom)
            XCTAssertEqual(f.line().copyLatestShortcut, custom)
            line.saveCopyLatestShortcut(KeyShortcut(keyCode: -1, modifiers: cmdKey, keyLabel: "invalid"))
            XCTAssertEqual(line.copyLatestShortcut, custom)
            line.saveCopyLatestShortcut(nil); XCTAssertNil(f.line().copyLatestShortcut)
            f.defaults.set(Data("bad".utf8), forKey: "copyLatestShortcut"); XCTAssertNil(line.copyLatestShortcut)
        }
    }
    @MainActor func testHotKeysCanCoexistAndConflictsPreserveRegistration() throws {
        let modifiers = controlKey | optionKey | cmdKey
        let first = HotKey(keyCode: kVK_F18, modifiers: modifiers) {}
        let second = HotKey(keyCode: kVK_F19, modifiers: modifiers) {}
        defer { first.invalidate(); second.invalidate() }
        XCTAssertTrue(first.isRegistered); XCTAssertTrue(second.isRegistered)
        let conflict = HotKey(keyCode: kVK_F18, modifiers: modifiers) {}
        XCTAssertFalse(conflict.isRegistered); XCTAssertTrue(first.isRegistered)
        first.invalidate(); XCTAssertFalse(first.isRegistered)
        let replacement = HotKey(keyCode: kVK_F18, modifiers: modifiers) {}; defer { replacement.invalidate() }
        XCTAssertTrue(replacement.isRegistered); XCTAssertTrue(second.isRegistered)
    }
    @MainActor func testHotKeyEventsRouteToTheirOwnCallbackOnly() throws {
        var firstCalls = 0, secondCalls = 0
        let modifiers = controlKey | optionKey | cmdKey
        let first = HotKey(keyCode: kVK_F16, modifiers: modifiers) { firstCalls += 1 }
        let second = HotKey(keyCode: kVK_F17, modifiers: modifiers) { secondCalls += 1 }
        defer { first.invalidate(); second.invalidate() }
        XCTAssertTrue(first.isRegistered); XCTAssertTrue(second.isRegistered)
        for hotKey in [first, second, first] {
            var event: EventRef?
            XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                GetCurrentEventTime(), UInt32(kEventAttributeUserEvent), &event), noErr)
            let localEvent = try XCTUnwrap(event)
            var id = EventHotKeyID(signature: 0x5445_4E44, id: hotKey.identifier)
            XCTAssertEqual(SetEventParameter(localEvent, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID),
                MemoryLayout<EventHotKeyID>.size, &id), noErr)
            XCTAssertEqual(SendEventToEventTarget(localEvent, GetApplicationEventTarget()), noErr)
            ReleaseEvent(localEvent)
        }
        let deadline = Date().addingTimeInterval(2)
        while (firstCalls != 2 || secondCalls != 1) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertEqual(firstCalls, 2); XCTAssertEqual(secondCalls, 1)
    }
    @MainActor private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
}
