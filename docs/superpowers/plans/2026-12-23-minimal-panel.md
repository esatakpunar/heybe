# Minimal Panel Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** İpe asılı üç rafı, ekranın ortasında açılan tek listelik klavye odaklı bir panelle değiştirmek (yalnız Mac).

**Architecture:** `QuickPanelModel` listeyi doğrudan `LibraryStore`'dan okur; arama, filtre ve seçimi tutar. `QuickPanelWindow` (`NSPanel`) tuşları `QuickPanelKey` ile komuta çevirir, `QuickPanelView` çizer. `AppDelegate` mevcut yapıştırma, önizleme, ⌘K ve seçici akışlarını bu modele bağlar; `Line` yalnız yakalama ve depolama adaptörü olarak kalır.

**Tech Stack:** Swift 5 dil modu, AppKit, SwiftUI, XCTest, macOS 14+. Yeni bağımlılık yok.

**Spec:** `docs/superpowers/specs/2026-12-23-minimal-panel-design.md`

## Global Constraints

- `windows/` ve `contracts/shelf-behavior.json` değişmez.
- Panel 640 × 440 pt, köşe 14 pt, satır 44 pt, küçük resim 32 pt, geçiş 120 ms; Hareketi Azalt açıksa geçiş yok.
- Panel tuşları sabittir; yalnız ⌃⌥T Ayarlar'dan değişir.
- Yakalama varsayılanları (görsel ve metin kapalı) değişmez.
- `LICENSE` ve `THIRD_PARTY_NOTICES.md` kalır. Yeni metinlerde "Tendedero" geçmez.
- Metinler `L("English key")` ile yazılır ve dokuz `.lproj` dosyasının hepsinde bulunur; kullanılmayan anahtar kalmaz.
- Testler yapay veri, geçici klasör ve izole `UserDefaults` / `NSPasteboard` kullanır.
- Yalnız `minimal-panel` dalına yerel commit. Push yok.
- Bilinen eski hata: `LibraryFocusNativeTests` içinde 2 test (3 doğrulama) bu işten önce de düşüyor. Başka hiçbir test düşmemeli.
- Commit mesajları şu satırla biter: `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`

## Review Focus

1. Hızlı yazıp hemen Enter: eski listedeki öğe değil, yazılan aramanın ilk sonucu kopyalanır (Task 2).
2. Japonca, Korece, Çince yazarken Enter, Space ve oklar bileşimi yönetir, paneli değil (Task 4).
3. Panel açıkken yeni kopya gelirse seçim aynı öğede kalır, sıra numarasında değil (Task 2).
4. Dosyası silinmiş görsel kopyalanınca panel açık kalır, hata gösterir, pano değişmez (Task 3).
5. Yüzlerce öğede ↓ basılı tutulunca liste sayfa sonunda takılmaz (Task 2).

## Dosya haritası

| Dosya (`Sources/Tendedero/`) | Sorumluluk |
| --- | --- |
| `QuickPanelModel.swift` (yeni) | Satırlar, arama, filtre, seçim, öğe işlemleri |
| `QuickPanelKey.swift` (yeni) | Tuş olayı → `QuickPanelCommand`; saf işlev |
| `QuickPanelWindow.swift` (yeni) | `NSPanel`, odak, konum, geçiş, tuş yönlendirme |
| `QuickPanelView.swift` (yeni) | SwiftUI görünüm, arama alanı, satır, sürükleme |
| `ShelfPreviewSession.swift` | Panel listesinde gezen önizleme oturumu |
| `AppDelegate.swift` | Bağlama; raf yaşam döngüsü kalkar |
| `LibraryStore.swift` | Tekrar kopyalanan link başa gelir |
| Task 7'de silinenler | `LineView`, `LinePanel`, `PeggedView`, `CaptureFlight`, `GrabArea`, `TextShelfView`, `LinkShelfView`, `LineLayout`, `LineKeyboard` sınıfı, `ShelfSearch*`, `ShelfRenderState`, `ShelfPresentation`, `FullScreen` |

---

### Task 1: Hızlı test betiği ve linkin başa gelmesi

**Files:**
- Create: `scripts/test-fast.sh`
- Modify: `Sources/Tendedero/LibraryStore.swift:647-677`
- Test: `Tests/ImageHistoryTests/QuickPanelModelTests.swift` (yeni)

**Interfaces:**
- Produces: `bash scripts/test-fast.sh [Class ...]`; `captureLink` tekrar kopyada `createdAt` günceller. Test yardımcısı `QuickPanelFixture` (`store: LibraryStore`, `defaults`, `board: NSPasteboard`, `clock: Date`, geçici klasör, `cleanUp()`).

- [ ] **Step 1: `scripts/test-fast.sh` yaz.** `swift build --build-tests`, ardından `swift test list --skip-build` çıktısından sınıf listesi. Argüman varsa yalnız o sınıflar. Sınıfları 4 parçaya bölüp `xcrun xctest -XCTest <liste> .build/debug/TendederoPackageTests.xctest` ile aynı anda çalıştırır, log'ları `.build/test-fast/` altına yazar. Koşan test sayısı listedeki sayıya eşit değilse veya bir parça düşerse çıkış kodu 1; düşen testleri ve toplamı basar.
- [ ] **Step 2: Çalıştır:** `bash scripts/test-fast.sh`. Beklenen: 793 test, yalnız bilinen `LibraryFocusNativeTests` hataları.
- [ ] **Step 3: Düşen testi yaz**

```swift
func testRecopiedLinkMovesToFrontOfMixedList() throws {
    let link = try store.captureLink(URL(string: "https://example.com/a")!)
    clock += 1; let text = try XCTUnwrap(store.captureText("later"))
    clock += 1; _ = try store.captureLink(URL(string: "https://example.com/a")!)
    XCTAssertEqual(try store.query(LibraryQuery(scope: .shelf)).map(\.id), [link.id, text.id])
}
```

- [ ] **Step 4: Çalıştır:** `bash scripts/test-fast.sh QuickPanelModelTests`. Beklenen: FAIL, sıra ters.
- [ ] **Step 5: `captureLink` düzelt.** Var olan kayıtta `createdAt` da ilerler. Yeni tarih, metin ve görselin kullandığı `frontDate(_:)` ile hesaplanan ve mevcut `orderedDate`'ten küçük olmayan değerdir.
- [ ] **Step 6: Tüm testleri çalıştır.** Eski sırayı bekleyen link testi varsa yalnız sıra beklentisini güncelle.
- [ ] **Step 7: Commit:** `feat: move re-copied links to the front`

### Task 2: Liste, arama, filtre ve seçim modeli

**Files:**
- Create: `Sources/Tendedero/QuickPanelModel.swift`
- Test: `Tests/ImageHistoryTests/QuickPanelModelTests.swift`

**Interfaces:**
- Consumes: `LibraryStore.queryAsync`, `store.$revision`, `store.$searchRevision`.
- Produces:

```swift
@MainActor final class QuickPanelModel: ObservableObject {
    static let pageSize = 200
    init(store: LibraryStore, pasteboard: NSPasteboard = .general, debounce: TimeInterval = 0.08)
    @Published private(set) var rows: [LibraryRecord]
    @Published private(set) var query: String
    @Published private(set) var kind: LibraryKind?      // nil = Tümü
    @Published private(set) var pinnedOnly: Bool
    @Published private(set) var selectedIDs: Set<UUID>
    @Published private(set) var focusedID: UUID?
    @Published var notice: String?
    @Published private(set) var isLoading: Bool
    var actionIDs: [UUID] { get }                       // seçim, liste sırasında
    func reset()                                        // her açılışta
    func setQuery(_ value: String)
    func setKind(_ value: LibraryKind?)
    func cycleKind(_ delta: Int)                        // nil, .image, .text, .link; döner
    func togglePinnedOnly()
    func select(_ id: UUID, toggle: Bool = false)
    func move(_ delta: Int, extending: Bool = false)    // uçlarda durur
    func moveToBoundary(last: Bool)
    func loadMoreIfNeeded(_ id: UUID)
    func whenSettled(_ action: @escaping () -> Void)
    var onVisibleLinks: (([UUID]) -> Void)?             // görünen linkler; başlık ve küçük resim isteği
    func rowBecameVisible(_ id: UUID)                   // loadMoreIfNeeded ve onVisibleLinks'i tetikler
}
```

- [ ] **Step 1: Testleri yaz** (`settle()` yardımcı: `isLoading == false` olana dek run loop, en çok 5 sn)

```swift
testResetShowsMixedKindsNewestFirstAndSelectsFirst
  // görsel, metin, link yakala → rows.map(\.kind) == [.link, .text, .image]; focusedID == rows[0].id
testQueryMatchesTextAndTurkishLetters      // "ISI" araması "ısı raporu" metnini bulur
testKindCyclesAndWraps                     // nil→image→text→link→nil; cycleKind(-1) ters yönde
testPinnedOnlyFiltersRows
testExtendingSelectionKeepsListOrder       // move(1, extending:true) ×2 → actionIDs == ilk üç satır
testToggleSelectAddsAndRemovesOneRow
testResetClearsQueryKindPinnedOnlyAndSelection
testActionRequestedDuringSearchRunsOnNewResults
  // setQuery("beta"); whenSettled { seen = focusedID } → seen == beta kaydının id'si
testNewCaptureKeepsSelectionOnSameItem
  // ikinci satır seçiliyken captureText → focusedID değişmez
testMovingDownCrossesPageBoundary          // 450 metin; move(1) × 449 (settle ile) → focusedID == en eski kayıt
testStaleQueryResultNeverReplacesNewer     // setQuery("a"); setQuery("beta") → yalnız beta
testVisibleLinkRequestsMetadataAndOtherKindsDoNot
```

- [ ] **Step 2: Çalıştır, düştüğünü gör.**
- [ ] **Step 3: Modeli yaz.** Sorgu `LibraryQuery(scope: .shelf, kind:, search:)`, `searchMode = .text`, `sort = .newest`. Her yükleme kuşak numarası taşır; eski kuşağın yanıtı atılır. Sayfalama `offset` ile değil `limit += pageSize` ile yapılır (yakalama sırasında satır atlanmaz). Arama veya filtre değişince ilk satır seçilir; `revision` yenilemesinde seçim id ile korunur, seçili öğe yok olduysa aynı sıradaki satıra geçer. `whenSettled` bekleyen yükleme yoksa hemen çalışır; `reset()` bekleyenleri siler.
- [ ] **Step 4: Çalıştır:** `bash scripts/test-fast.sh QuickPanelModelTests`. Beklenen: PASS.
- [ ] **Step 5: Commit:** `feat: add quick panel list model`

### Task 3: Kopyalama, sabitleme, kaldırma, geri alma

**Files:**
- Modify: `Sources/Tendedero/QuickPanelModel.swift`
- Test: `Tests/ImageHistoryTests/QuickPanelActionTests.swift`

**Interfaces:**
- Consumes: `LibraryTransfer.pasteboardItems/dragItems`, `ClipboardTransfer.write(_:to:)`, `store.records/markCopied/toggleFavorite/removeFromShelf/undoShelfRemoval`.
- Produces: `@discardableResult func copy(_ ids: [UUID]? = nil) -> Bool`, `func togglePin()`, `func removeFromList()`, `func undoRemoval()`, `func dragItems(for id: UUID) -> [ShelfDragItem]`, `func id(atVisibleSlot slot: Int, firstVisible: UUID?) -> UUID?`.

- [ ] **Step 1: Testleri yaz**

```swift
testCopyWritesSelectionInListOrderAndKeepsRowOrder   // pano "b\n\na"; rows sırası aynı
testCopyMissingImageFailsWithoutTouchingPasteboard   // dosyayı sil → copy() == false, notice != nil, board.changeCount aynı
testPinTogglesFavoriteForSelection
testRemoveSelectsNextSurvivorAndUndoRestoresIt       // ortadakini kaldır → odak sonraki; undo → odak geri gelen
testRemoveLastRowSelectsPrevious
testDragOutsideSelectionUsesOnlyDraggedRow
testVisibleSlotCountsFromFirstVisibleRow             // slot 0 = firstVisible; liste dışı → nil
```

- [ ] **Step 2: Çalıştır, düştüğünü gör.**
- [ ] **Step 3: İşlemleri yaz.** Hatalar `notice = error.localizedDescription` olur, `throw` edilmez.
- [ ] **Step 4: Çalıştır, geçtiğini gör. Commit:** `feat: add quick panel item actions`

### Task 4: Tuşlar, pencere ve görünüm

**Files:**
- Create: `Sources/Tendedero/QuickPanelKey.swift`, `QuickPanelWindow.swift`, `QuickPanelView.swift`
- Modify: `Tests/UITests/UIHarness.swift` (yapay veriyle yalnız paneli açan kip)
- Test: `Tests/ImageHistoryTests/QuickPanelKeyTests.swift`, `QuickPanelWindowTests.swift`

**Interfaces:**
- Produces:

```swift
enum QuickPanelCommand: Equatable {
    case move(Int, extending: Bool), filter(Int), copyAndClose, copy, paste, copySlot(Int)
    case preview, pin, pinnedOnly, remove, undo, library, settings, actions, openLink, cancel
}
struct QuickPanelKeyState { var queryIsEmpty: Bool; var hasTextSelection: Bool; var isComposing: Bool }
enum QuickPanelKey { static func command(for event: NSEvent, state: QuickPanelKeyState) -> QuickPanelCommand? }

@MainActor final class QuickPanelWindow: NSPanel {
    init(model: QuickPanelModel, reduceMotion: @escaping () -> Bool)
    var onCommand: ((QuickPanelCommand) -> Void)?
    var onResignKey: (() -> Void)?
    var onBeforeMouseKeyFocus: (() -> Void)?
    static func frame(in visible: NSRect) -> NSRect
    static func screenUnderPointer() -> NSScreen?
    func present(on screen: NSScreen?)
    func dismiss(completion: (() -> Void)? = nil)
    func focusSearch()
}
```

- [ ] **Step 1: Tuş testlerini yaz.** Tablo testi, spec'teki her satır için bir olay: ↑↓ `move(∓1)`, ⇧↑↓ genişletir, Tab `filter(1)`, ⇧Tab `filter(-1)`, ↵ (36 ve 76) `copyAndClose`, ⌘↵ `paste`, ⌘1–⌘9 `copySlot(0…8)`, ⌘Y `preview`, ⌘P `pin`, ⇧⌘F `pinnedOnly`, ⌘⌫ `remove`, ⌘L `library`, ⌘, `settings`, ⌘K `actions`, ⌘O `openLink`, Esc `cancel`. Koşullular:

```swift
testSpacePreviewsOnlyWithEmptyQuery            // dolu → nil
testCommandCLeavesSelectedSearchTextToEditor   // hasTextSelection → nil, yoksa .copy
testCommandZUndoesRemovalOnlyWithEmptyQuery    // dolu → nil
testComposingTextOwnsEveryKey                  // isComposing → hepsi nil
testPlainLettersAreNeverCommands               // p, s, l, f, 1 → nil
```

- [ ] **Step 2: Pencere testlerini yaz**

```swift
testFrameIsCenteredSlightlyAboveMiddle
  // frame(in: 0,0,1440,900): width 640, height 440, midX 720, midY 900*0.56
testFrameFitsSmallScreen                       // 600×400 ekran → çerçeve ekranın içinde
testPresentFocusesSearchFieldWithoutActivatingApp // styleMask .nonactivatingPanel; firstResponder alan editörü
testTypingReachesModelQueryAndArrowMovesSelection
testDismissOrdersOutAndReduceMotionIsImmediate
```

- [ ] **Step 3: Çalıştır, düştüğünü gör.**
- [ ] **Step 4: Tuş ve pencereyi yaz.** `styleMask` `[.borderless, .nonactivatingPanel]`, `level = .floating`, `collectionBehavior` `[.moveToActiveSpace, .fullScreenAuxiliary]`, `canBecomeKey = true`, `hidesOnDeactivate = false`. Tuşlar `sendEvent` içinde, alan editöründen önce yorumlanır; `isComposing` alan editörünün `hasMarkedText()` değeridir.
- [ ] **Step 5: Görünümü yaz.** Arama alanı `NSTextField` sarmalayıcı. Filtre etiketleri: `L("All")`, `L("Images")`, `L("Texts")`, `L("Links")`. Satır: `displayTitle`, `RelativeDateTimeFormatter` (`.abbreviated`), sabitse `pin.fill`. Görsel küçük resmi `decodeThumbnail` ile arka planda ve `NSCache` ile. Tek tık seçer, ⌘ tık ekler, çift tık `copyAndClose`, sürükleme `NSDraggingSource` ile `dragItems`. Satır `onAppear` içinde `rowBecameVisible` çağırır. Odaktaki satır görünür kalacak şekilde kayar; satırlarda VoiceOver etiketi ve seçili durumu var. Boş liste: `L("Nothing copied yet")` ve kapalı olan yakalama için `L("Collect text")` / `L("Collect images")` düğmeleri. Sonuç yoksa `L("No matching items")`. Alt satır tuş ipuçlarını, `notice` varsa onu gösterir. Yeni anahtarlar dokuz dile çevrilir.
- [ ] **Step 6: Testleri çalıştır.** Beklenen: PASS.
- [ ] **Step 7: Gözle doğrula.** Harness'i yapay veriyle açıp açık ve koyu temada dolu, boş, sonuçsuz ve uzun metinli hâllerin ekran görüntüsünü al, spec çizimiyle karşılaştır.
- [ ] **Step 8: Commit:** `feat: add quick panel window and view`

### Task 5: Önizleme panel listesinde gezer

**Files:**
- Modify: `Sources/Tendedero/ShelfPreviewSession.swift` (sınıf adı `PanelPreviewSession` olur), `AppDelegate.swift:1180-1427`
- Test: `Tests/ImageHistoryTests/PanelPreviewSessionTests.swift`; `CrossShelfPreviewTests`, `PreviewRemovalTests` bununla değişir

**Interfaces:**
- Consumes: Task 2 ve 3 modeli.
- Produces: `init(model: QuickPanelModel, store: LibraryStore, id: UUID)`; `kind: LibraryKind`, `record: LibraryRecord?`, `ids`, `currentID`, `position`, `pinned`, `hasCurrentItem`; `move(_:)`, `moveToBoundary(last:)`, `movePage(_:)` (±10), `removeCurrent()`, `undoRemoval()`, `copy()`, `saveText(_:)`, `togglePin()`, `toggleFavorites()` — hepsi `Bool` döner. `AppDelegate.showPanelPreview(_ id: UUID)` ve `AppDelegate.panelModel: QuickPanelModel` (raflar Task 6'ya kadar önizlemeyi bu yöntemle açar).

- [ ] **Step 1: Testleri yaz**

```swift
testMoveCrossesKindsInListOrder       // link→metin→görsel; kind her adımda değişir, model.focusedID eşlik eder
testMoveSkipsRecordings
testSearchAndFilterLimitPreviewIDs
testRemoveAdvancesAndUndoReturns
testTogglingPinnedOnlyReconcilesToRemainingRow
testSaveTextUpdatesRecord
```

- [ ] **Step 2: Çalıştır, düştüğünü gör.**
- [ ] **Step 3: Oturumu ve `AppDelegate` önizleme yöntemlerini yaz.** `.up`/`.previous` = `move(-1)`, `.down`/`.next` = `move(1)`; `movePreviewShelf` silinir. Tür değişince aynı pencereye `installPreviewContent` kurulur. Kayıt `store.item` ile okunur. Ekran kaydı `line.quickLook` ile açılmaya devam eder. Metin kaydı `line.texts.updateText` yolunu kullanır.
- [ ] **Step 4: Çalıştır, geçtiğini gör. Commit:** `refactor: drive previews from the panel list`

### Task 6: Uygulamayı panele geçir

**Files:**
- Modify: `Sources/Tendedero/AppDelegate.swift`, `ActionBarCatalog.swift`, `StatusSummary.swift`
- Test: `Tests/ImageHistoryTests/QuickPanelLifecycleTests.swift`; `DirectPasteCoordinatorTests`, `ActionBarControllerTests` uyarlanır

**Interfaces:**
- Consumes: Task 2–5.
- Produces: `AppDelegate.quickPanel: QuickPanelWindow`, `installQuickPanel(reduceMotion:)`, `setRevealed(_:restoreApplication:)`, `isRevealed`. `ActionBarCatalog.Origin.line` → `.panel`.

- [ ] **Step 1: Testleri yaz**

```swift
testToggleOpensResetPanelAndTogglesClosed          // açılışta query "", kind nil, ilk satır
testPasteTargetIsCapturedBeforePanelTakesFocus     // DirectPaste fixture: hedef 101 kalır
testEnterCopiesThenClosesAndFailedCopyStaysOpen
testEscapeClearsQueryFirstThenCloses
testLosingKeyClosesUnlessOwnedWindowTookIt         // önizleme, ⌘K, seçici, uyarı açıkken kapanmaz
testNewCaptureNeverRevealsPanel
testActionBarPinsAndRemovesPanelSelection
```

- [ ] **Step 2: Çalıştır, düştüğünü gör.**
- [ ] **Step 3: Komutları bağla.** `copyAndClose`, `copy`, `paste`, `copySlot`, `preview`, `pin`, `remove` komutları `whenSettled` içinden çalışır. `panelModel.onVisibleLinks` `metadataService.request`'e bağlanır. `toggle()` `withPasteTargetForFocusHandoff` içinde `reset()`, `present(on:)`, `focusSearch()` çağırır. Kapanışta odak `previousApplication`'a döner; yapıştırmada hedefi yalnız `directPaste` geri getirir.
- [ ] **Step 4: Raf yaşam döngüsünü sil.** `comeDown`, `presentCapture`, `fly`, `fall`, `cardFrame`, `refresh`, `present`, `dismiss`, `reveal`, `tick`, fare izleme, menü çubuğu tıklama izleme, `keepPanelOnActiveSpace`, `updateMousePassThrough`, `updateCapacity`, `setSize`, `peeksAtNew`, `opensFromMenuBar`, `welcomed` açılışı (ilk çalıştırmada panel bir kez açılır). `hangCapture` yalnız `line.hang(url, quietly: true)` çağırır. Genel arama kısayolu kaydı kalkar.
- [ ] **Step 5: ⌘K kataloğunu düzelt.** Raf eylemleri (`toggleShelves`, `toggleImages/Texts/Links`, `switchShelf`, `select1…9`, `takeDownLeft/Right`) katalogdan çıkar; `.panel` kökeninde tuş ipuçları spec tablosundaki tuşlardır. Seçim `model.actionIDs`'ten gelir; ad verme, klasör, etiket, dışa aktarma, çöp ve işaretleme çalışır.
- [ ] **Step 6: Tüm testleri çalıştır. Commit:** `feat: replace the shelves with the quick panel`

### Task 7: Eski arayüzü, ayarları ve sözleri temizle

**Files:**
- Delete: dosya haritasındaki silinecekler (`KeyShortcut` `KeyboardBindings.swift`'e, `ShelfTheme` yerine düz sistem rengi `LibraryCollectionView`'e)
- Modify: `Line.swift`, `TextHistory.swift`, `LinkHistory.swift`, `KeyboardBindings.swift`, `SettingsWindow.swift`, dokuz `Localizable.strings`, `Tests/UITests/UIHarness.swift`, `.github/workflows/macos.yml`, `AGENTS.md`, `README.md`, `README.tr.md`, `docs/cross-platform-parity.md`
- Test: `SettingsTests.swift`, `QuickPanelSettingsTests.swift`

- [ ] **Step 1: Test yaz**

```swift
testRemovedShelfActionsAreGoneFromBindings   // KeyboardAction.allCases raf eylemlerini ve select1…9'u içermez
testStoredShelfBindingsAreIgnored            // eski "contextKeyboardBindingsV1" verisiyle Library tuşları çalışır
testLibraryAndPreviewDefaultsAreUnchanged    // P, S, L, F, E, M, C bağlamlarında aynı
```

- [ ] **Step 2: Görünüm dosyalarını sil.** Ardından `Line`, `TextHistory`, `LinkHistory` içinde `Sources/` altında başvurusu kalmayan üyeleri (kaydırma, kart boyutu, raf seçimi, sayfalama, rüzgâr, düşme, tema) sil. Yakalama, saklama, kopyalama ve Library'nin kullandığı üyeler kalır.
- [ ] **Step 3: Testleri ayıkla.** Bir test yalnız silinen davranışı sınıyorsa silinir; depolama, yakalama, yapıştırma, Library veya önizleme doğruluyorsa yeni API'ye taşınır. `CrossPlatformBehaviorContractTests.swift` silinir. Silinen her testin adı ve nedeni commit gövdesine yazılır.
- [ ] **Step 4: Ayarlar.** Raf görünürlüğü, renk, boyut, "Bring the line down" bölümü ve genel arama kısayolu kalkar. Değiştirilebilir tuş listesi yalnız Library ve önizlemeyi gösterir.
- [ ] **Step 5: Sözler.** `grep -niE '\b(line|shelf|shelves|hang|hung)\b' en.lproj` ve `grep -niE 'askı|asıl|ipe' tr.lproj` çıktısında arayüz anlamında söz kalmaz; "panel", "geçmiş" ve dokuz dildeki karşılıkları kullanılır. Çalıştır: `swift scripts/check-strings.swift`. Beklenen: çıkış 0, uyarı yok.
- [ ] **Step 6: Belgeler ve CI.** `AGENTS.md`: fork Mac öncelikli, raf sözleşmesinin Mac yarısı emekli, orijinal repoya push yok. `macos.yml`: Mac parity raporu üretme ve yükleme adımları kalkar. README'ler yeni paneli ve tuşları anlatır, orijinal projeye atıf ve lisans kalır.
- [ ] **Step 7: Çalıştır:** `bash scripts/test-fast.sh`, `python3 scripts/test-cross-platform-parity.py`, `python3 scripts/check-release-version.py --require-windows`, `python3 scripts/audit-public.py`, `python3 scripts/check-secrets.py`. Beklenen: yalnız bilinen eski hatalar.
- [ ] **Step 8: Commit:** `refactor: remove the hanging shelf interface`

### Task 8: Gerçek uygulamada kabul

- [ ] **Step 1: Derle:** `bash scripts/build-community.sh`. Beklenen: `build/ClipBoardLine Dev.app`, imza doğrulaması geçer.
- [ ] **Step 2: Kullanıcıya sor.** Orijinal ClipBoardLine çalışıyorsa kapatılmasını kullanıcıdan iste; kendin kapatma. Ekran görüntüsü teklifini reddet.
- [ ] **Step 3: Uçtan uca dene.** Yapay kopyalarla: aç, ara, Enter; TextEdit'e ⌘↵; tam ekran uygulama üstünde açma; ikinci Space'te açma; iki ekranda imlecin ekranı; dışarı tıklama; görselde Space ve işaretleme; ⌘⌫ ve ⌘Z; yeni ekran görüntüsünde panelin sessiz kalması. Denenemeyen madde raporda "denenmedi" diye yazılır.
- [ ] **Step 4:** Bulunan hataları önce düşen testle düzelt, commit et, sonucu ekran görüntüleriyle bildir.
