import AppKit
import CryptoKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

/// The Secure Enclave with its prompt replaced: `userAgrees` is the user's answer.
@MainActor final class SyntheticVaultKeys: VaultKeys {
    var isAvailable = true, userAgrees = true, prompts = 0
    var macIdentity = Data("this mac".utf8)
    func makeKey() throws -> (representation: Data, publicKey: Data) {
        let key = P256.KeyAgreement.PrivateKey(); return (key.rawRepresentation, key.publicKey.x963Representation)
    }
    func unlock(_ representation: Data, reason: String) async throws -> VaultKeyAgreement {
        prompts += 1
        guard userAgrees else { throw ProtectedVault.Failure.cancelled }
        let key = try P256.KeyAgreement.PrivateKey(rawRepresentation: representation)
        return { try key.sharedSecretFromKeyAgreement(with: $0) }
    }
}

@MainActor final class ProtectedItemsTests: HistoryTestCase {
    private let sample = "zebraquartz and paper lanterns"

    private func fixture() throws -> (f: SyntheticFixture, store: LibraryStore, keys: SyntheticVaultKeys, items: ProtectedItems, code: String) {
        let f = try SyntheticFixture()
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let keys = SyntheticVaultKeys(), items = ProtectedItems(store: store, keys: keys), code = RecoveryCode.make()
        try items.vault.create(recoveryCode: code)
        return (f, store, keys, items, code)
    }
    /// Every file under the fixture that still contains the text, in any case.
    private func filesContaining(_ text: String, in f: SyntheticFixture) throws -> [String] {
        let files = FileManager.default.enumerator(at: f.folder, includingPropertiesForKeys: [.isRegularFileKey])!.compactMap { $0 as? URL }
        return try files.filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }.filter {
            String(decoding: try Data(contentsOf: $0), as: UTF8.self).lowercased().contains(text.lowercased())
        }.map(\.lastPathComponent)
    }

    func testHidingLeavesNoReadableCopyInAnyLibraryFile() async throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let old = try XCTUnwrap(store.captureText(sample)); try store.trash([old.id])
        let record = try XCTUnwrap(store.captureText(sample))
        for index in 0..<40 { _ = try store.captureText("filler \(index)") }
        try store.markCopied([record.id]); try store.update(record.id) { $0.text = "zebraquartz draft" }; try store.update(record.id) { $0.text = self.sample }
        _ = try LibraryTransfer.materialize(XCTUnwrap(store.item(record.id)), store: store)
        XCTAssertFalse(try filesContaining("zebraquartz", in: f).isEmpty, "The search must be able to find it")

        try items.hide(record.id, name: "Server password")
        XCTAssertEqual(try filesContaining("zebraquartz", in: f), [])
        XCTAssertNil(try store.item(old.id), "The same text in Trash is erased too")
        let hidden = try XCTUnwrap(store.item(record.id))
        XCTAssertTrue(hidden.isProtected); XCTAssertNil(hidden.text); XCTAssertEqual(hidden.displayTitle, "Server password"); XCTAssertNotNil(hidden.retainedAt)
        XCTAssertEqual(try store.query(LibraryQuery(scope: .shelf, search: "server")).map(\.id), [record.id])
        XCTAssertTrue(try store.query(LibraryQuery(scope: .shelf, search: "zebraquartz")).isEmpty)
        XCTAssertEqual(try store.query(LibraryQuery(scope: .shelf)).count, 41, "Everything else stays")
        let content = try await items.open(record.id); XCTAssertEqual(content.text, sample)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: items.vault.file.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testAFailedWriteKeepsTheReadableOriginal() throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)), folder = items.vault.file.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        XCTAssertThrowsError(try items.hide(record.id, name: "Password"))
        XCTAssertEqual(try store.item(record.id)?.text, sample)
    }

    func testOpeningNeedsTheUserEveryTime() async throws {
        let (f, store, keys, items, _) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)); try items.hide(record.id, name: "Password")
        XCTAssertEqual(keys.prompts, 0, "Hiding does not ask")
        _ = try await items.open(record.id); _ = try await items.open(record.id); XCTAssertEqual(keys.prompts, 2)
        keys.userAgrees = false
        do { _ = try await items.open(record.id); XCTFail("Opened without the user") }
        catch { XCTAssertEqual(error as? ProtectedVault.Failure, .cancelled) }
        XCTAssertTrue(try XCTUnwrap(store.item(record.id)).isProtected)
    }

    func testAlteredOrSwappedEntriesAreRefused() async throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let first = try XCTUnwrap(store.captureText(sample)), second = try XCTUnwrap(store.captureText("another secret"))
        try items.hide(first.id, name: "One"); try items.hide(second.id, name: "Two")
        let url = items.vault.file, good = try Data(contentsOf: url)
        func rewrite(_ change: (inout [String: Any]) -> Void) throws {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [String: Any]), entries = try XCTUnwrap(root["items"] as? [String: Any])
            change(&entries); root["items"] = entries
            try JSONSerialization.data(withJSONObject: root).write(to: url)
        }
        try rewrite { $0[first.id.uuidString] = $0[second.id.uuidString] }
        do { _ = try await items.open(first.id); XCTFail("Opened a swapped entry") } catch { XCTAssertEqual(error as? ProtectedVault.Failure, .damaged) }
        try good.write(to: url); let original = try await items.open(first.id); XCTAssertEqual(original.text, sample)
        try Data("not a vault".utf8).write(to: url)
        let third = try XCTUnwrap(store.captureText("third secret"))
        XCTAssertThrowsError(try items.hide(third.id, name: "Three"))
        XCTAssertEqual(try Data(contentsOf: url), Data("not a vault".utf8), "An unreadable vault is never overwritten")
        XCTAssertEqual(try store.item(third.id)?.text, "third secret")
    }

    func testStopHidingBringsBackTextAndLinks() async throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let link = try store.captureLink(XCTUnwrap(URL(string: "https://example.com/zebraquartz?q=1")))
        try items.hide(link.id, name: "Invite"); XCTAssertEqual(try filesContaining("zebraquartz", in: f), [])
        try await items.stopHiding(link.id)
        let back = try XCTUnwrap(store.item(link.id))
        XCTAssertFalse(back.isProtected); XCTAssertEqual(back.kind, .link); XCTAssertEqual(back.originalURL, "https://example.com/zebraquartz?q=1"); XCTAssertEqual(back.title, "Invite")
        XCTAssertEqual(try store.captureLink(XCTUnwrap(back.linkURL)).id, link.id, "It is an ordinary link again")
        do { _ = try await items.open(link.id); XCTFail("The encrypted copy must be gone") } catch { XCTAssertEqual(error as? ProtectedVault.Failure, .missing) }
    }

    func testTheRecoveryCodeOpensItemsWithoutThisMacsKey() async throws {
        let (f, store, _, items, code) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)); try items.hide(record.id, name: "Password")
        // A new Mac: the file arrived, the old chip did not.
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: items.vault.file)) as? [String: Any])
        root["deviceKey"] = P256.KeyAgreement.PrivateKey().rawRepresentation.base64EncodedString()
        try JSONSerialization.data(withJSONObject: root).write(to: items.vault.file)
        do { _ = try await items.open(record.id); XCTFail("Opened with a foreign key") } catch {}
        XCTAssertThrowsError(try items.vault.restore(recoveryCode: RecoveryCode.make())) { XCTAssertEqual($0 as? ProtectedVault.Failure, .wrongCode) }
        try items.vault.restore(recoveryCode: code.lowercased().replacingOccurrences(of: "-", with: " "))
        let content = try await items.open(record.id); XCTAssertEqual(content.text, sample)
    }

    func testANewRecoveryCodeReplacesTheOldOne() async throws {
        let (f, store, keys, items, code) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)); try items.hide(record.id, name: "Password")
        let fresh = RecoveryCode.make()
        try await items.vault.replaceRecoveryCode(with: fresh, reason: "test"); XCTAssertEqual(keys.prompts, 1)
        XCTAssertThrowsError(try items.vault.restore(recoveryCode: code))
        try items.vault.restore(recoveryCode: fresh)
        let content = try await items.open(record.id); XCTAssertEqual(content.text, sample)
        XCTAssertFalse(String(decoding: try Data(contentsOf: items.vault.file), as: UTF8.self).contains(fresh))
    }

    func testProtectedItemsCannotLeaveOrBeOverwrittenByOtherPaths() throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)), plain = try XCTUnwrap(store.captureText("plain")); try items.hide(record.id, name: "Password")
        let both = try store.records([record.id, plain.id])
        XCTAssertThrowsError(try LibraryTransfer.pasteboardItems(both)); XCTAssertThrowsError(try LibraryTransfer.dragItems(both, store: store))
        XCTAssertThrowsError(try LibraryTransfer.exportSources(both, store: store))
        XCTAssertThrowsError(try store.update(record.id) { $0.text = "" }, "An editor draft must not replace the hidden content")
        try store.nameAndPin(record.id, name: "Renamed"); XCTAssertEqual(try store.item(record.id)?.title, "Renamed")
        f.date.addTimeInterval(400 * 86_400); try store.prune()
        XCTAssertNil(try store.item(record.id)?.deletedAt, "Protected items do not expire")
        XCTAssertNotNil(try store.item(plain.id)?.deletedAt)
    }

    func testDeletingForGoodAlsoDeletesTheEncryptedContent() async throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)); try items.hide(record.id, name: "Password")
        try store.trash([record.id]); try store.restore([record.id])
        let kept = try await items.open(record.id); XCTAssertEqual(kept.text, sample)
        try store.trash([record.id]); try store.deletePermanently([record.id])
        XCTAssertFalse(String(decoding: try Data(contentsOf: items.vault.file), as: UTF8.self).contains(record.id.uuidString))
    }

    func testACopyIsMarkedPrivateAndClearedUnlessSomethingNewerWasCopied() throws {
        let board = NSPasteboard(name: .init("protected-\(UUID())")); defer { board.releaseGlobally() }
        let clipboard = ProtectedClipboard(), content = ProtectedContent(kind: .text, text: sample)
        XCTAssertTrue(ClipboardTransfer.write(ProtectedClipboard.items(content), to: board))
        XCTAssertEqual(board.string(forType: .string), sample)
        XCTAssertFalse(ClipboardWatcher.privateTypes.isDisjoint(with: board.types ?? []), "Clipboard apps are told to skip it")
        clipboard.clearLater(board); clipboard.clearNow(); XCTAssertNil(board.string(forType: .string))
        ClipboardTransfer.write(ProtectedClipboard.items(content), to: board); clipboard.clearLater(board)
        board.clearContents(); board.setString("newer", forType: .string); clipboard.clearNow()
        XCTAssertEqual(board.string(forType: .string), "newer")
        clipboard.clearLater(board); clipboard.clearNow(); XCTAssertEqual(board.string(forType: .string), "newer", "Only protected copies are cleared")
    }

    func testRecoveryCodesAreLongRandomAndForgiving() throws {
        let code = RecoveryCode.make(); XCTAssertEqual(code.filter { $0 != "-" }.count, 32); XCTAssertNotEqual(code, RecoveryCode.make())
        XCTAssertEqual(RecoveryCode.normalized(" " + code.lowercased() + "\n"), RecoveryCode.normalized(code))
        XCTAssertEqual(RecoveryCode.normalized(String(repeating: "O", count: 31) + "l"), String(repeating: "0", count: 31) + "1")
        XCTAssertNil(RecoveryCode.normalized("too short")); XCTAssertNil(RecoveryCode.normalized(code + "A"))
    }

    func testThePanelAndLibraryAskForAProtectedItemInsteadOfShowingIt() throws {
        _ = NSApplication.shared
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)), plain = try XCTUnwrap(store.captureText("plain")); try items.hide(record.id, name: "Password")
        let board = NSPasteboard(name: .init("protected-ui-\(UUID())")); defer { board.releaseGlobally() }
        board.clearContents(); board.setString("before", forType: .string)
        let panel = QuickPanelModel(store: store, pasteboard: board, debounce: 0); panel.reset()
        let settled = expectation(description: "rows"); panel.whenSettled { settled.fulfill() }; wait(for: [settled], timeout: 5)
        panel.select(record.id)
        XCTAssertNil(panel.editableRow); XCTAssertFalse(panel.copy()); XCTAssertEqual(board.string(forType: .string), "before")
        XCTAssertTrue(panel.dragItems(for: record.id).isEmpty)
        XCTAssertEqual(PanelPreviewSession(model: panel, id: plain.id).ids, [plain.id], "Walking through previews passes over it")

        let library = LibraryModel(store: store, copyPasteboard: board)
        var copied: [UUID] = [], shown: [UUID] = []
        library.onProtectedCopy = { copied.append($0) }; library.onProtectedPreview = { shown.append($0) }
        library.copyCurrent(record.id); XCTAssertEqual(copied, [record.id]); XCTAssertEqual(board.string(forType: .string), "before")
        let previews = LibraryPreviewController(model: library); previews.show(record.id)
        XCTAssertEqual(shown, [record.id]); XCTAssertNil(previews.window)
    }

    func testActionsOfferHidingOnlyWhereItWorks() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let bindings = KeyboardBindings(defaults: f.defaults)
        func enabled(_ action: ActionBarAction, _ c: ActionBarCatalog.Context) throws -> Bool {
            try XCTUnwrap(ActionBarCatalog.entries(context: c, bindings: bindings).first { $0.action == action }).command.isEnabled
        }
        var c = ActionBarCatalog.Context(); c.selectedCount = 1; c.kind = .text; c.hasItems = true; c.canProtect = true
        XCTAssertTrue(try enabled(.menu(.hideContent), c)); XCTAssertFalse(try enabled(.menu(.stopHiding), c))
        c.kind = .image; XCTAssertFalse(try enabled(.menu(.hideContent), c))
        c.kind = .text; c.isProtected = true
        XCTAssertFalse(try enabled(.menu(.hideContent), c)); XCTAssertTrue(try enabled(.menu(.stopHiding), c))
        XCTAssertTrue(try enabled(.keyboard(.copy), c)); XCTAssertFalse(try enabled(.keyboard(.editText), c)); XCTAssertFalse(try enabled(.keyboard(.export), c))
        c.isProtected = false; c.canProtect = false; XCTAssertFalse(try enabled(.menu(.hideContent), c), "No security chip")
    }

    private func alterVault(_ items: ProtectedItems, _ change: (inout [String: Any]) throws -> Void) throws {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: items.vault.file)) as? [String: Any])
        try change(&root); try JSONSerialization.data(withJSONObject: root).write(to: items.vault.file)
    }

    /// A damaged key once stopped the whole Mac inside its security chip, so
    /// only the exact key this Mac made may ever be handed over.
    func testADamagedOrForeignKeyNeverReachesTheSecurityChip() async throws {
        let (f, store, keys, items, code) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample)), other = try XCTUnwrap(store.captureText("other")); try items.hide(record.id, name: "Password")
        func expectRefusal(_ line: UInt = #line) async {
            do { _ = try await items.open(record.id); XCTFail("Opened", line: line) } catch { XCTAssertEqual(error as? ProtectedVault.Failure, .foreignKey, line: line) }
            do { try await items.vault.replaceRecoveryCode(with: RecoveryCode.make(), reason: "test"); XCTFail("Replaced", line: line) } catch { XCTAssertEqual(error as? ProtectedVault.Failure, .foreignKey, line: line) }
            XCTAssertThrowsError(try items.hide(other.id, name: "Other"), line: line); XCTAssertEqual(try? store.item(other.id)?.text, "other", line: line)
            XCTAssertEqual(keys.prompts, 0, line: line)
        }
        let good = try Data(contentsOf: items.vault.file)
        try alterVault(items) { root in
            var key = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(root["deviceKey"] as? String))); key[key.count / 2] ^= 1
            root["deviceKey"] = key.base64EncodedString()
        }
        await expectRefusal()
        try good.write(to: items.vault.file); keys.macIdentity = Data("another mac".utf8)
        await expectRefusal()
        XCTAssertEqual(try items.vault.restore(recoveryCode: code), 0)
        let content = try await items.open(record.id); XCTAssertEqual(content.text, sample)
    }

    func testAnEmptyVaultFromAnotherMacStartsOver() async throws {
        let (f, store, keys, items, _) = try fixture(); defer { f.cleanup() }
        XCTAssertFalse(items.vault.needsSetup)
        keys.macIdentity = Data("another mac".utf8); XCTAssertTrue(items.vault.needsSetup)
        try items.vault.create(recoveryCode: RecoveryCode.make()); XCTAssertFalse(items.vault.needsSetup)
        let record = try XCTUnwrap(store.captureText(sample)); try items.hide(record.id, name: "Password")
        keys.macIdentity = Data("a third mac".utf8)
        XCTAssertFalse(items.vault.needsSetup, "Items inside are never replaced"); XCTAssertThrowsError(try items.vault.create(recoveryCode: RecoveryCode.make()))
    }

    func testANewCodeIsShownOnlyWhenEveryItemCanUseIt() async throws {
        let (f, store, keys, items, code) = try fixture(); defer { f.cleanup() }
        let first = try XCTUnwrap(store.captureText(sample)), second = try XCTUnwrap(store.captureText("second")); try items.hide(first.id, name: "One"); try items.hide(second.id, name: "Two")
        try alterVault(items) { root in
            var entries = try XCTUnwrap(root["items"] as? [String: Any]); entries[second.id.uuidString] = ["device": "AAAA", "recovery": "AAAA"]; root["items"] = entries
        }
        var asked = 0
        do { try await items.vault.replaceRecoveryCode(with: RecoveryCode.make(), reason: "test") { asked += 1; return true }; XCTFail("Replaced") } catch {}
        XCTAssertEqual(asked, 0)
        XCTAssertThrowsError(try items.vault.restore(recoveryCode: code), "On the same Mac nothing is given up")
        keys.macIdentity = Data("another mac".utf8)
        XCTAssertEqual(try items.vault.restore(recoveryCode: code), 1, "One damaged item does not block the others")
        let content = try await items.open(first.id); XCTAssertEqual(content.text, sample)
    }

    func testALinkPreviewThatArrivesLateIsNotSavedToAHiddenLink() async throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let link = try store.captureLink(XCTUnwrap(URL(string: "https://example.com/late")))
        var release: CheckedContinuation<Void, Never>?
        let service = LinkMetadataService(store: store, enabled: { true }, fetch: { _ in
            await withCheckedContinuation { release = $0 }; return LinkMetadata(title: "zebraquartz page")
        })
        service.request([link.id])
        for _ in 0..<500 where release == nil { try await Task.sleep(nanoseconds: 2_000_000) }
        try items.hide(link.id, name: "Invite"); try XCTUnwrap(release).resume()
        for _ in 0..<500 where service.pendingCount > 0 { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertEqual(service.pendingCount, 0)
        XCTAssertNil(try store.item(link.id)?.metadataTitle); XCTAssertEqual(try filesContaining("zebraquartz", in: f), [])
        XCTAssertThrowsError(try store.update(link.id) { $0.metadataTitle = "page" }); XCTAssertThrowsError(try store.update(link.id) { $0.thumbnailPath = "/x" })
    }

    func testHidingALinkRefreshesLinkLists() throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let link = try store.captureLink(XCTUnwrap(URL(string: "https://example.com/list")))
        try items.hide(link.id, name: "Invite"); XCTAssertTrue(store.changedKinds.contains(.link)); XCTAssertTrue(store.changedKinds.contains(.text))
    }

    func testAnotherCopyOfTheAppCannotOverwriteAHiddenItem() throws {
        let (f, store, _, items, _) = try fixture(); defer { f.cleanup() }
        let record = try XCTUnwrap(store.captureText(sample))
        let lock = open(items.vault.file.deletingLastPathComponent().appendingPathComponent(".lock").path, O_CREAT | O_RDWR, 0o600)
        XCTAssertGreaterThanOrEqual(lock, 0); XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0)
        XCTAssertThrowsError(try items.hide(record.id, name: "Password")) { XCTAssertEqual($0 as? ProtectedVault.Failure, .busy) }
        XCTAssertEqual(try store.item(record.id)?.text, sample)
        close(lock); try items.hide(record.id, name: "Password"); XCTAssertTrue(items.isProtected(record.id))
    }

    func testRecoveryCodeWindowsAreCentered() throws {
        _ = NSApplication.shared
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func check(_ alert: NSAlert, _ line: UInt = #line, _ match: (NSView) -> Bool) throws {
            alert.layout()
            let content = try XCTUnwrap(alert.window.contentView), found = views(in: content).filter(match)
            XCTAssertFalse(found.isEmpty, line: line)
            for view in found {
                let frame = view.convert(view.bounds, to: content)
                XCTAssertEqual(frame.midX, content.bounds.midX, accuracy: 4, "\(type(of: view)) \(frame) in \(content.bounds)", line: line)
                XCTAssertTrue(content.bounds.contains(frame), "\(type(of: view)) \(frame) in \(content.bounds)", line: line)
            }
        }
        let code = RecoveryCode.make()
        try check(ProtectedItemPrompts.recoveryCodeAlert(code, clipboard: ProtectedClipboard())) { ($0 as? NSButton)?.title == L("Copy code") || $0.accessibilityLabel() == code }
        let (entry, field) = ProtectedItemPrompts.recoveryCodeEntryAlert(); try check(entry) { $0 === field }
    }
}
